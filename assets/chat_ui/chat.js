(() => {
  "use strict";
  const session = document.currentScript.nonce;
  const byId = id => document.getElementById(id);
  const reader = byId("reader");
  const draft = byId("draft");
  const messages = byId("messages");
  const rows = new Map();
  let historySignature;
  // Opening index.html directly previews the same stylesheet as the app.
  if (!window.ChatHost && !window.chrome?.webview) {
    document.querySelectorAll("button").forEach(button => { button.disabled = true; });
    draft.placeholder = "样式预览 · 在 App 中发送消息";
    draft.readOnly = true;
    document.querySelector(".effort-select").disabled = true;
    byId("effortCtl").hidden = true;
    document.body.dataset.preview = "true";
    return;
  }
  let conversation;
  let revision = 0;
  let streaming = false;
  let busy = false;
  let following = true;
  const mobile = matchMedia("(max-width:600px)");
  const jump = byId("bottom");
  let followFrame = 0;

  // Layout may change twice in one frame (keyboard, growing draft, reply).
  // Read the final height just once, and respect a manual scroll meanwhile.
  function followLatest() {
    if (followFrame || !following || !rows.size) return;
    followFrame = requestAnimationFrame(() => {
      followFrame = 0;
      if (following && rows.size) reader.scrollTop = reader.scrollHeight;
    });
  }

  function fitDraft() {
    if (!mobile.matches) {
      draft.style.height = "";
      return;
    }
    draft.style.height = "0px";
    draft.style.height = draft.scrollHeight + "px";
  }
  window.addEventListener("resize", fitDraft);
  if (window.ResizeObserver) new ResizeObserver(followLatest).observe(reader);

  function send(action, value) {
    const packet = JSON.stringify({ session, conversation, action, value, revision });
    if (window.ChatHost) window.ChatHost.postMessage(packet);
    else window.chrome?.webview?.postMessage(packet);
  }

  // Build a fresh DOM tree from Markdown output. Only text, formatting tags,
  // and explicit HTTP links reach the live page.
  const formatting = new Set("P BR HR H1 H2 H3 H4 H5 H6 UL OL LI STRONG EM DEL BLOCKQUOTE PRE CODE TABLE THEAD TBODY TR TH TD".split(" "));
  function copyMarkup(node) {
    if (node.nodeType === Node.TEXT_NODE) return document.createTextNode(node.data);
    const tag = node.nodeName;
    let element;
    if (tag === "A" && /^https?:\/\//i.test(node.getAttribute("href") || "")) {
      const url = node.getAttribute("href");
      element = document.createElement("button");
      element.type = "button";
      element.className = "text-link";
      element.addEventListener("click", () => send("link", url));
    } else {
      element = formatting.has(tag) ? document.createElement(tag) : document.createDocumentFragment();
    }
    for (const child of node.childNodes) element.append(copyMarkup(child));
    return element;
  }

  function updateMessage(message, entering) {
    let row = rows.get(message.id);
    if (!row) {
      row = document.createElement("article");
      row.className = message.role;
      if (entering) {
        row.classList.add("arrive");
        row.addEventListener("animationend", () => row.classList.remove("arrive"), {once:true});
      }
      const author = document.createElement("div");
      author.className = "author";
      const details = document.createElement("details");
      const summary = document.createElement("summary");
      summary.textContent = "思考过程";
      const reasoning = document.createElement("div");
      reasoning.className = "reasoning";
      details.append(summary, reasoning);
      const body = document.createElement("div");
      body.className = "content";
      row.append(author, details, body);
      rows.set(message.id, row);
    }
    const [author, details, body] = row.children;
    body.classList.toggle("plain", message.html == null);
    if (author.textContent !== message.label) author.textContent = message.label;
    author.hidden = message.role === "assistant" && message.label === "Expert Chat";
    details.hidden = !message.reasoning;
    if (details.lastChild.textContent !== (message.reasoning || "")) {
      details.lastChild.textContent = message.reasoning || "";
    }
    if (message.html != null) {
      const template = document.createElement("template");
      template.innerHTML = message.html;
      body.replaceChildren(copyMarkup(template.content));
    } else {
      // The usual plain streaming update only adds a suffix.
      const old = body.firstChild;
      if (old?.nodeType === Node.TEXT_NODE && !old.nextSibling && message.text.startsWith(old.data)) {
        old.appendData(message.text.slice(old.length));
      } else {
        body.textContent = message.text;
      }
    }
  }

  function updateButton() {
    const button = byId("submit");
    button.setAttribute("aria-label", streaming ? "停止" : "发送");
    button.classList.toggle("stopping", Boolean(streaming));
    button.disabled = streaming ? false : busy || !draft.value.trim();
  }

  function setMenu(open) {
    byId("add-menu").hidden = !open;
    byId("add-button").setAttribute("aria-expanded", String(open));
  }
  function renderHistory(state) {
    byId("history").hidden = !state.showSidebar;
    if (!state.showSidebar) return;
    const signature = JSON.stringify([state.conversation, state.history]);
    if (historySignature === signature) return;
    historySignature = signature;
    const groups = document.createDocumentFragment();
    for (const group of state.history) {
      const heading = document.createElement("div");
      heading.className = "grp-t";
      heading.textContent = group.label;
      groups.append(heading);
      for (const item of group.items) {
        const button = document.createElement("button");
        button.type = "button";
        button.className = "item";
        button.setAttribute("aria-current", String(item.id === state.conversation));
        button.textContent = item.title;
        button.title = item.title;
        button.onclick = () => send("select", item.id);
        groups.append(button);
      }
    }
    byId("history-groups").replaceChildren(groups);
  }
  window.expertChatSession = session;
  window.renderChat = state => {
    const entering = mobile.matches && !state.reduceMotion && state.streamingHere && !streaming &&
      (conversation === state.conversation || (busy && conversation == null));
    if (conversation !== state.conversation) {
      setMenu(false);
      conversation = state.conversation;
      rows.clear();
      messages.replaceChildren();
      revision = 0;
      following = true;
      jump.hidden = true;
    }
    renderHistory(state);
    for (const message of state.changed) updateMessage(message, entering);
    if (state.order) {
      const ids = new Set(state.order);
      for (const [id, row] of rows) {
        if (!ids.has(id)) { row.remove(); rows.delete(id); }
      }
      state.order.forEach((id, index) => {
        const row = rows.get(id);
        if (messages.children[index] !== row) messages.insertBefore(row, messages.children[index] || null);
      });
    }
    if (state.revision >= revision && draft.value !== state.draft) {
      draft.value = state.draft;
      fitDraft();
    }
    streaming = state.streamingHere;
    busy = state.busy;
    const last = messages.lastElementChild;
    if (last?.classList.contains("assistant")) {
      last.classList.toggle("waiting", streaming && last.querySelector("details").hidden);
    }
    if (state.order || !rows.size) {
      document.body.dataset.empty = String(rows.size === 0);
      byId("welcome").hidden = rows.size > 0;
      if (!rows.size) {
        byId("greeting").textContent = state.ready ? "今天想聊点什么？" : "开始一段对话";
        document.querySelector(".setup-note").hidden = state.ready;
        for (const button of document.querySelectorAll(".quick-actions button")) {
          const action = button.dataset.action;
          button.hidden = action === "setup" ? state.ready : !state.ready || (action === "recent" && !state.recent);
        }
        document.querySelector('[data-action="recent"]').title = state.recent || "";
        byId("recent-subtitle").textContent = state.recent || "";
      }
    }
    document.body.dataset.reduceMotion = String(!!state.reduceMotion);
    byId("effortCtl").hidden = !state.thinking || !state.supportsEffort;
    for (const b of document.querySelectorAll("[data-effort]")) {
      b.setAttribute("aria-pressed", String(b.dataset.effort === state.effort));
    }
    document.querySelector(".effort-select").value = state.effort;
    for (const [name, value] of Object.entries(state.style)) {
      document.documentElement.style.setProperty(name, value);
    }
    document.documentElement.style.colorScheme = state.dark ? "dark" : "light";
    document.body.dataset.density = state.density;
    document.body.dataset.messages = state.messageStyle;
    document.body.dataset.markdown = state.markdownStyle;
    document.querySelector('[data-action="thinking"]').setAttribute("aria-pressed", state.thinking);
    const search = document.querySelector('[data-action="search"]');
    search.setAttribute("aria-pressed", state.searchEnabled);
    const searchLabel = byId("searchLab");
    if (searchLabel.textContent !== state.searchLabel) searchLabel.textContent = state.searchLabel;
    searchLabel.dataset.short = state.searchEnabled ? state.searchLabel.replace(/^联网\s*·?\s*/, "") || "联网" : "关";
    search.setAttribute("aria-label", state.searchLabel);
    updateButton();
    followLatest();
  };

  document.addEventListener("click", event => {
    if (event.target.closest("#add-button")) {
      setMenu(byId("add-menu").hidden);
      return;
    }
    setMenu(false);
    const action = event.target.closest("[data-action]")?.dataset.action;
    if (action) send(action, draft.value);
  });
  document.querySelector(".effort-select").addEventListener("change", e => send("effort-" + e.target.value));
  draft.addEventListener("input", () => { revision++; fitDraft(); send("draft", draft.value); updateButton(); });
  draft.addEventListener("paste", event => {
    if (event.clipboardData?.files.length) { event.preventDefault(); send("pasteFile", draft.value); }
  });
  document.addEventListener("dragover", event => event.preventDefault());
  document.addEventListener("drop", event => event.preventDefault());
  document.addEventListener("keydown", event => {
    if (event.key === "Escape" && !byId("add-menu").hidden) {
      setMenu(false);
      byId("add-button").focus();
    }
    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "n") {
      event.preventDefault();
      send("new");
    }
  });
  draft.addEventListener("keydown", event => {
    if (event.key === "Enter" && !event.shiftKey && !event.isComposing && event.keyCode !== 229) {
      event.preventDefault();
      if (!streaming && !busy && draft.value.trim()) byId("composer").requestSubmit();
    }
  });
  byId("composer").addEventListener("submit", event => {
    event.preventDefault();
    if (streaming) send("stop");
    else if (!busy && draft.value.trim()) { busy = true; updateButton(); send("send", draft.value); }
  });
  reader.addEventListener("scroll", () => {
    if (!rows.size) return;
    const atBottom = reader.scrollHeight - reader.scrollTop - reader.clientHeight < 80;
    if (following !== atBottom) { following = atBottom; send("following", atBottom); }
    jump.hidden = atBottom;
  });
  jump.onclick = () => {
    const smooth = mobile.matches && document.body.dataset.reduceMotion !== "true" &&
      !matchMedia("(prefers-reduced-motion: reduce)").matches;
    reader.scrollTo({top:reader.scrollHeight, behavior:smooth ? "smooth" : "auto"});
  };
  send("ready");
})();
