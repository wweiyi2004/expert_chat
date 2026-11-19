(() => {
  const body = document.body;
  const device = document.getElementById('device');
  const shell = device.querySelector('.app-shell');
  const chatBody = device.querySelector('.chat-body');
  const contextPanel = document.getElementById('contextPanel');
  const searchPanel = document.getElementById('searchPanel');
  const overlay = document.getElementById('appOverlay');
  const modalTitle = document.getElementById('modalTitle');
  const modalEyebrow = document.getElementById('modalEyebrow');
  const modalContent = document.getElementById('modalContent');
  const messageInput = document.getElementById('messageInput');
  const conversation = document.getElementById('conversation');
  const chatScroll = document.getElementById('chatScroll');
  const toast = document.getElementById('toast');
  const validScreens = new Set(['chat', 'tools', 'study', 'studio', 'terminal', 'settings']);
  let currentDevice = 'desktop';
  let toastTimer;
  let replyTimer;

  const icon = (name, className = '') => `<svg class="${className}" aria-hidden="true"><use href="#i-${name}"/></svg>`;

  function showToast(message) {
    clearTimeout(toastTimer);
    toast.querySelector('span').textContent = message;
    toast.classList.add('show');
    toastTimer = setTimeout(() => toast.classList.remove('show'), 2300);
  }

  function closePopovers() {
    device.querySelectorAll('.composer-popover').forEach((popover) => { popover.hidden = true; });
    device.querySelectorAll('[data-popover]').forEach((button) => button.setAttribute('aria-expanded', 'false'));
  }

  function closeSidebar() {
    shell.classList.remove('sidebar-open');
  }

  function closeModal() {
    overlay.hidden = true;
    modalContent.replaceChildren();
  }

  function closeAuxiliaryPanels() {
    contextPanel.classList.remove('open');
    chatBody.classList.remove('details-open');
    searchPanel.hidden = true;
  }

  function setDevice(name) {
    currentDevice = name === 'mobile' ? 'mobile' : 'desktop';
    device.classList.toggle('is-mobile', currentDevice === 'mobile');
    device.classList.toggle('is-desktop', currentDevice === 'desktop');
    document.querySelectorAll('[data-device]').forEach((button) => {
      const active = button.dataset.device === currentDevice;
      button.classList.toggle('active', active);
      button.setAttribute('aria-pressed', String(active));
    });
    document.getElementById('previewLabel').textContent = currentDevice === 'mobile' ? '手机端 · 390 × 844' : '桌面端 · 1280 × 800';
    closeSidebar();
    closePopovers();
    closeAuxiliaryPanels();
  }

  function setScreen(name) {
    if (!validScreens.has(name)) return;
    device.querySelectorAll('.screen').forEach((screen) => screen.classList.toggle('active', screen.dataset.screen === name));
    const primary = ['study', 'studio', 'terminal'].includes(name) ? 'tools' : name;
    device.querySelectorAll('.primary-nav [data-go], .bottom-nav [data-go]').forEach((button) => button.classList.toggle('active', button.dataset.go === primary));
    document.querySelectorAll('.screen-shortcuts [data-go]').forEach((button) => button.classList.toggle('active', button.dataset.go === name || (name === 'terminal' && button.dataset.go === 'tools')));
    closeSidebar();
    closeModal();
    closePopovers();
    closeAuxiliaryPanels();
  }

  function setTheme(preference) {
    const dark = preference === 'dark' || (preference === 'system' && window.matchMedia('(prefers-color-scheme: dark)').matches);
    body.dataset.theme = dark ? 'dark' : 'light';
    document.querySelector('#themeToggle use').setAttribute('href', dark ? '#i-sun' : '#i-moon');
    document.getElementById('themeToggle').setAttribute('aria-label', dark ? '切换浅色模式' : '切换深色模式');
    document.querySelectorAll('[data-theme-choice]').forEach((button) => button.classList.toggle('active', button.dataset.themeChoice === preference));
    body.dataset.themePreference = preference;
  }

  function openModal(name) {
    closePopovers();
    const templates = {
      'new-chat': {
        eyebrow: 'NEW CONVERSATION',
        title: '开始新的会话',
        content: `<div class="modal-options">
          <button type="button" data-go="chat">${icon('chat')}<span><strong>普通对话</strong><small>提问、分析文档或使用联网工具</small></span>${icon('chevron-right', 'end-icon')}</button>
          <button type="button" data-go="studio">${icon('pen')}<span><strong>导演故事</strong><small>选择角色与世界书，开始新的故事</small></span>${icon('chevron-right', 'end-icon')}</button>
          <button type="button" data-go="studio">${icon('users')}<span><strong>角色同台</strong><small>让多个角色在同一场景中互动</small></span>${icon('chevron-right', 'end-icon')}</button>
        </div>`,
      },
      'conversation-menu': {
        eyebrow: 'CONVERSATION',
        title: '会话操作',
        content: `<div class="modal-menu">
          <button type="button" data-toast="会话已重命名">${icon('edit')}重命名</button>
          <button type="button" data-toast="已导出为 Markdown">${icon('share')}导出 Markdown</button>
          <button type="button" data-toast="已生成会话大纲">${icon('layers')}查看会话大纲</button>
          <button class="danger" type="button" data-toast="原型中不会删除真实数据">${icon('trash')}删除会话</button>
        </div>`,
      },
      search: {
        eyebrow: 'SEARCH',
        title: '搜索会话',
        content: `<label class="search-field">${icon('search')}<input id="conversationSearch" type="search" placeholder="搜索标题或正文…" autocomplete="off"></label>
          <div class="search-results"><span>最近会话</span>
            <button type="button" data-go="chat" data-search-text="用户反馈分析 首次使用 搜索">${icon('chat')}用户反馈分析<small>刚刚</small></button>
            <button type="button" data-go="chat" data-search-text="产品发布计划 发布">${icon('chat')}产品发布计划<small>昨天</small></button>
            <button type="button" data-go="chat" data-search-text="林晚 旧书店 故事">${icon('book')}林晚 · 旧书店<small>周二</small></button>
            <button type="button" data-go="chat" data-search-text="DeepSeek 接入问题 模型">${icon('cpu')}DeepSeek 接入问题<small>周一</small></button>
          </div>`,
      },
    };
    const template = templates[name];
    if (!template) return;
    modalEyebrow.textContent = template.eyebrow;
    modalTitle.textContent = template.title;
    modalContent.innerHTML = template.content;
    overlay.hidden = false;
    if (name === 'search') {
      requestAnimationFrame(() => document.getElementById('conversationSearch')?.focus());
    }
  }

  function setThinkingEnabled(enabled) {
    const toggle = document.getElementById('thinkingSwitch');
    const tool = document.getElementById('thinkingTool');
    toggle.classList.toggle('on', enabled);
    toggle.setAttribute('aria-checked', String(enabled));
    tool.classList.toggle('selected', enabled);
    document.getElementById('thinkingButtonLabel').textContent = enabled ? tool.dataset.effortLabel || '标准' : '关闭';
    document.getElementById('contextThinking').textContent = enabled ? tool.dataset.effortLabel || '标准' : '关闭';
  }

  function selectThinkingEffort(button) {
    const values = {
      low: { label: '轻量', description: '更快回答，适合简单整理' },
      standard: { label: '标准', description: '平衡速度与推理质量' },
      deep: { label: '深入', description: '充分推理，适合复杂问题' },
    };
    const value = values[button.dataset.thinkingEffort];
    if (!value) return;
    document.querySelectorAll('[data-thinking-effort]').forEach((option) => option.classList.toggle('active', option === button));
    document.getElementById('thinkingDescription').textContent = value.description;
    const tool = document.getElementById('thinkingTool');
    tool.dataset.effortLabel = value.label;
    setThinkingEnabled(true);
  }

  function selectSearchMode(button) {
    const labels = { auto: '自动', quick: '快速', deep: '深入', off: '关闭' };
    const mode = button.dataset.searchMode;
    if (!(mode in labels)) return;
    document.querySelectorAll('[data-search-mode]').forEach((option) => option.classList.toggle('active', option === button));
    document.getElementById('searchButtonLabel').textContent = labels[mode];
    document.getElementById('searchTool').classList.toggle('selected', mode !== 'off');
    document.getElementById('contextSearch').textContent = labels[mode];
  }

  function sendMessage() {
    const text = messageInput.value.trim();
    if (!text) {
      showToast('先输入一个问题或要求');
      messageInput.focus();
      return;
    }
    clearTimeout(replyTimer);
    closePopovers();
    const user = document.createElement('article');
    user.className = 'message user-message';
    const userContent = document.createElement('div');
    userContent.className = 'user-content';
    const paragraph = document.createElement('p');
    paragraph.textContent = text;
    userContent.appendChild(paragraph);
    user.appendChild(userContent);
    conversation.appendChild(user);

    const assistant = document.createElement('article');
    assistant.className = 'message assistant-message pending-message';
    assistant.innerHTML = `<div class="assistant-avatar">${icon('logo')}</div><div class="assistant-content"><div class="assistant-meta"><strong>Expert</strong><span>DeepSeek</span></div><div class="waiting-reply"><i></i><i></i><i></i><span>正在思考</span></div></div>`;
    conversation.appendChild(assistant);
    messageInput.value = '';
    messageInput.style.height = '32px';
    chatScroll.scrollTo({ top: chatScroll.scrollHeight, behavior: 'smooth' });
    replyTimer = setTimeout(() => {
      const waiting = assistant.querySelector('.waiting-reply');
      if (!waiting) return;
      waiting.className = 'answer-prose prototype-reply';
      waiting.textContent = '已收到你的要求。在正式 Flutter 版本中，这里会按当前思考强度与搜索策略流式生成回答。';
      chatScroll.scrollTo({ top: chatScroll.scrollHeight, behavior: 'smooth' });
    }, 850);
  }

  document.addEventListener('click', (event) => {
    const target = event.target;
    const go = target.closest('[data-go]');
    if (go) {
      if (go.dataset.title) document.getElementById('conversationTitle').textContent = go.dataset.title;
      setScreen(go.dataset.go);
      return;
    }

    const deviceButton = target.closest('[data-device]');
    if (deviceButton) {
      setDevice(deviceButton.dataset.device);
      return;
    }

    const modalButton = target.closest('[data-open-modal]');
    if (modalButton) {
      openModal(modalButton.dataset.openModal);
      return;
    }

    if (target.closest('[data-close-modal]')) {
      closeModal();
      return;
    }

    if (target.closest('[data-open-sidebar]')) {
      shell.classList.add('sidebar-open');
      return;
    }
    if (target.closest('[data-close-sidebar]')) {
      closeSidebar();
      return;
    }

    const expander = target.closest('[data-expand]');
    if (expander) {
      const panel = document.getElementById(expander.dataset.expand);
      panel.hidden = !panel.hidden;
      expander.classList.toggle('expanded', !panel.hidden);
      expander.setAttribute('aria-expanded', String(!panel.hidden));
      return;
    }

    if (target.closest('[data-open-search]')) {
      closeAuxiliaryPanels();
      searchPanel.hidden = false;
      return;
    }
    if (target.closest('#searchClose')) {
      searchPanel.hidden = true;
      return;
    }
    if (target.closest('#detailsClose')) {
      closeAuxiliaryPanels();
      return;
    }
    if (target.closest('#detailsToggle')) {
      searchPanel.hidden = true;
      const open = !contextPanel.classList.contains('open');
      contextPanel.classList.toggle('open', open);
      chatBody.classList.toggle('details-open', open);
      return;
    }

    const popoverButton = target.closest('[data-popover]');
    if (popoverButton) {
      const name = popoverButton.dataset.popover;
      const popover = document.getElementById(`${name}Popover`);
      const willOpen = popover.hidden;
      closePopovers();
      popover.hidden = !willOpen;
      popoverButton.setAttribute('aria-expanded', String(willOpen));
      return;
    }

    const thinkingEffort = target.closest('[data-thinking-effort]');
    if (thinkingEffort) {
      selectThinkingEffort(thinkingEffort);
      return;
    }
    if (target.closest('#thinkingSwitch')) {
      const enabled = !document.getElementById('thinkingSwitch').classList.contains('on');
      setThinkingEnabled(enabled);
      return;
    }
    const searchMode = target.closest('[data-search-mode]');
    if (searchMode) {
      selectSearchMode(searchMode);
      return;
    }

    const feature = target.closest('[data-feature]');
    if (feature) {
      const enabled = !feature.classList.contains('on');
      feature.classList.toggle('on', enabled);
      feature.setAttribute('aria-checked', String(enabled));
      const openButton = feature.closest('.feature-item').querySelector('[data-go]');
      if (openButton) openButton.hidden = !enabled;
      showToast(`${feature.dataset.feature}已${enabled ? '开启' : '关闭'}，数据仍保留在本机`);
      return;
    }

    const studioTab = target.closest('[data-studio-tab]');
    if (studioTab) {
      document.querySelectorAll('[data-studio-tab]').forEach((tab) => tab.classList.toggle('active', tab === studioTab));
      document.querySelectorAll('[data-studio-panel]').forEach((panel) => {
        const active = panel.dataset.studioPanel === studioTab.dataset.studioTab;
        panel.hidden = !active;
        panel.classList.toggle('active', active);
      });
      return;
    }

    const settingsTab = target.closest('[data-settings-tab]');
    if (settingsTab) {
      document.querySelectorAll('[data-settings-tab]').forEach((tab) => tab.classList.toggle('active', tab === settingsTab));
      document.querySelectorAll('[data-settings-panel]').forEach((panel) => {
        const active = panel.dataset.settingsPanel === settingsTab.dataset.settingsTab;
        panel.hidden = !active;
        panel.classList.toggle('active', active);
      });
      return;
    }

    const themeChoice = target.closest('[data-theme-choice]');
    if (themeChoice) {
      setTheme(themeChoice.dataset.themeChoice);
      return;
    }
    if (target.closest('#themeToggle')) {
      setTheme(body.dataset.theme === 'dark' ? 'light' : 'dark');
      return;
    }

    const preference = target.closest('.preference-segments button');
    if (preference) {
      preference.parentElement.querySelectorAll('button').forEach((button) => button.classList.toggle('active', button === preference));
      showToast('界面偏好已更新');
      return;
    }

    const accent = target.closest('[data-accent]');
    if (accent) {
      document.documentElement.style.setProperty('--accent', accent.dataset.accent);
      document.querySelectorAll('[data-accent]').forEach((button) => button.classList.toggle('active', button === accent));
      return;
    }

    const toastButton = target.closest('[data-toast]');
    if (toastButton) {
      closeModal();
      showToast(toastButton.dataset.toast);
      return;
    }

    const copyButton = target.closest('[data-copy]');
    if (copyButton) {
      const text = device.querySelector('.answer-prose')?.innerText || '';
      navigator.clipboard?.writeText(text).catch(() => {});
      showToast(copyButton.dataset.copy);
      return;
    }

    if (target.closest('#sendButton')) {
      sendMessage();
      return;
    }

    if (!target.closest('.composer-popover') && !target.closest('[data-popover]')) closePopovers();
  });

  messageInput.addEventListener('input', () => {
    messageInput.style.height = '32px';
    messageInput.style.height = `${Math.min(messageInput.scrollHeight, 100)}px`;
  });

  messageInput.addEventListener('keydown', (event) => {
    if (event.key === 'Enter' && !event.shiftKey && !event.isComposing) {
      event.preventDefault();
      sendMessage();
    }
  });

  document.addEventListener('input', (event) => {
    if (event.target.id !== 'conversationSearch') return;
    const query = event.target.value.trim().toLowerCase();
    modalContent.querySelectorAll('[data-search-text]').forEach((result) => {
      result.hidden = !result.dataset.searchText.toLowerCase().includes(query);
    });
  });

  document.addEventListener('keydown', (event) => {
    const modifier = event.ctrlKey || event.metaKey;
    if (modifier && event.key.toLowerCase() === 'n') {
      event.preventDefault();
      openModal('new-chat');
    }
    if (modifier && event.key.toLowerCase() === 'k') {
      event.preventDefault();
      openModal('search');
    }
    if (event.key === 'Escape') {
      closeModal();
      closeSidebar();
      closePopovers();
      closeAuxiliaryPanels();
    }
  });

  window.matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => {
    if (body.dataset.themePreference === 'system') setTheme('system');
  });

  setDevice(window.matchMedia('(max-width: 520px)').matches ? 'mobile' : 'desktop');
  setTheme('light');
  setScreen('chat');
})();
