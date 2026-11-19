# 04 · 服务端接口契约（server/）

> 代码基线：`fix/post-rollback-bugs`。范围：`server/gateway`、`server/mcp_server`、`server/document_core`、`server/doc_edit`、`server/edge`、`server/authservice`。
> `server/.venv` 与 `server/dist/`（PyInstaller 产物）视为第三方/构建输出，不计入接口。
> 所有路径与签名按源码原文抄录，括号内为 `文件:行号`。

---

## 0. 组件与端口总览

| 组件 | 入口 | 默认端口 | 角色 | 位置 |
| --- | --- | ---: | --- | --- |
| 独立文档 MCP Server | `uvicorn mcp_server.app.main:app` | 8790 | **当前主链路**：单用户文档上传/检查/编辑/转换，仅 MCP | `server/mcp_server/app/main.py:400-427` |
| Gateway | `uvicorn gateway.app.main:app` | 8790 | 兼容部署：长任务 REST + 文档 REST + 文档 MCP + 管理页 | `server/gateway/app/main.py:1225-1780` |
| Document 编辑 REST | `uvicorn app.main:app` | 8787 | 旧 REST 适配层，也作为 router 被 Gateway 挂载 | `server/doc_edit/app/main.py:47,324` |
| AuthService | `docker compose -p expert-chat-auth` | 8080（仅回环） | 上游 OIDC 身份服务（不承担下游 RBAC） | `server/authservice/compose.yml:46-54` |
| Nginx 边缘 | `install-edge.sh` | 80 / 443 | IP HTTPS、反代、限流、上传不缓冲 | `server/edge/nginx-expert-chat.conf:6-105` |

两份文档 MCP 实现共用 `document_core`，但**存储表与工具集合不同**（见 §4、§5）。

---

## 1. HTTP 端点清单

### 1.1 Gateway（`server/gateway/app/main.py`）

认证列中的“Bearer”统一指 `Authorization: Bearer <token>`；`—` 表示不校验。

| 方法 | 路径 | 认证 / 权限 | 请求 | 成功响应 | 位置 |
| --- | --- | --- | --- | --- | --- |
| GET | `/health` | 无 | — | `{ok, version, upstream_configured, model, active_tasks, authentication}` | `:1265-1274` |
| GET | `/v1/health` | 无 | — | 同 `/health` | `:1277-1279` |
| GET | `/v1/capabilities` | Bearer + `gateway.use` | — | `{protocol_version:1, gateway_version, capabilities:{id:meta}, account:{sub,display_name,is_admin}}` | `:1282-1302` |
| GET | `/v1/me` | Bearer（仅身份，无权限位） | — | `{sub, display_name, auth_kind, enabled, is_admin, permissions[], quotas:{storage_bytes,storage_used_bytes,concurrent_tasks,active_tasks}}` | `:1305-1331` |
| POST | `/v1/files`（别名 `/files`，`include_in_schema=False`） | Bearer + `files.write`，限流组 `upload` | `multipart/form-data`：`file` | `{id, name, size_bytes}`，`id` 形如 `file_<uuid4hex>` | `:1334-1386` |
| DELETE | `/v1/files/{file_id}`（别名 `/files/{file_id}`） | Bearer + `files.write` | — | `{deleted: true, id}` | `:1389-1420` |
| POST | `/v1/tasks`（别名 `/tasks`） | Bearer + `tasks.create` | `CreateTaskRequest`（见 §1.2） | 任务快照（见 §1.3） | `:1423-1492` |
| GET | `/v1/tasks/{task_id}`（别名 `/tasks/...`） | Bearer + `tasks.read` | — | 任务快照 | `:1495-1501` |
| GET | `/v1/tasks/{task_id}/events` | Bearer + `tasks.read` | `after`（默认 0，≥0）、`limit`（默认 200，1–1000） | `{events:[{id,type,data,created_at}], next_after}` | `:1504-1530` |
| POST | `/v1/tasks/{task_id}/cancel` | Bearer + `tasks.cancel` | — | 任务快照（`cancel_requested=1`） | `:1533-1553` |
| GET | `/admin` | 无（静态 HTML） | — | `admin.html`，`text/html` | `:1574-1576` |
| GET | `/v1/admin/overview` | Bearer + `is_admin` | — | `{version, users, storage_bytes, active_workers, task_statuses, recent_failures, permission_catalog, auth, rate_limits}` | `:1579-1615` |
| GET | `/v1/admin/users` | 管理员 | `limit`（1–500，默认 100）、`offset` | `{items:[user], total}` | `:1618-1639` |
| PUT | `/v1/admin/users/{owner_sub}` | 管理员 | `UpdateGatewayUserRequest`（见 §1.4） | 单个 user JSON | `:1642-1706` |
| GET | `/v1/admin/tasks` | 管理员 | `status?`、`owner_sub?`、`limit`（1–500） | `{items:[{id,owner_sub,status,prompt,model,progress,detail,error,created_at,updated_at}]}` | `:1709-1732` |
| POST | `/v1/admin/tasks/{task_id}/cancel` | 管理员 | — | 任务快照（跨账户，事件带 `{"by":"admin"}`） | `:1735-1752` |
| GET | `/v1/admin/audit` | 管理员 | `limit`（1–500）、`after_id` | `{items:[{id,actor_sub,action,target_sub,resource_type,resource_id,detail,created_at}]}` | `:1755-1771` |
| POST | `/v1/documents/edit` | Bearer + `documents.edit`，限流组 `upload` | `multipart/form-data`：`file`、`patch`（UTF-8 JSON 字符串）、`filename?` | `200` + 文件流（`Content-Disposition: attachment`） | `server/doc_edit/app/main.py:136-222`，Gateway 挂载见 `gateway/app/main.py:1226,1776` |
| POST | `/v1/documents/convert` | Bearer + `documents.convert`，限流组 `upload` | multipart：`file`、`target_format`、`filename?`、`output_filename?` | `200` + 文件流 | `server/doc_edit/app/main.py:225-311` |
| POST/GET/DELETE | `/mcp` | MCP Bearer（见 §3） | MCP JSON-RPC 2.0 | MCP 结果 / SSE（按 SDK） | 挂载 `gateway/app/main.py:1780` |
| GET | `/.well-known/oauth-protected-resource/mcp` | 无 | — | RFC 9728 元数据，`resource` = `GATEWAY_MCP_PUBLIC_URL` | 由 MCP SDK 路由暴露；测试 `gateway/test_gateway.py:607-616` |

Gateway **不代理任何 LLM/上游 HTTP 接口**：`LLM_BASE_URL` 仅由后台 Worker 以 `POST {LLM_BASE_URL}/chat/completions` 形式出站调用（`gateway/app/main.py:632-644`），不对外暴露。

### 1.2 请求模型

```python
class InputMessage(BaseModel):          # gateway/app/main.py:518-520
    role: str
    text: str

class CreateTaskRequest(BaseModel):     # gateway/app/main.py:523-529
    prompt: str = Field(min_length=1)
    file_ids: list[str] = Field(min_length=1)
    instructions: str = ""
    messages: list[InputMessage] = Field(default_factory=list)
    model: str | None = None
    client_request_id: str | None = Field(default=None, max_length=200)
```

`model` 缺省取服务端 `LLM_MODEL`；为空则任务 `failed`。`file_ids` 必须全部属于当前 `sub`，否则 `400 detail="文件不存在：…"`（`:1450-1460`）。

### 1.3 任务快照与状态机

`_task_json`（`gateway/app/main.py:557-573`）返回：

```json
{"id","status","output_text","progress","detail","error","last_event_id","created_at","updated_at"}
```

| 状态 | 含义 | 写入点 |
| --- | --- | --- |
| `queued` | 已排队 / 重启后恢复 | `:1468`、`:1198` |
| `running` | Worker 执行中 | `:599` |
| `completed` | 完成，`output_text` 为最终文本 | `:846-854` |
| `failed` | 失败，`error` 为原因 | `:873-876` |
| `cancelled` | 用户/管理员取消，或启动时清理“已请求取消”的孤儿任务 | `:865-872`、`:1191-1196` |

事件类型（`_event` 调用点）：`queued`、`progress{progress,detail}`、`output_delta{delta}`、`completed{output_text}`、`failed{error}`、`cancelled{}`、`cancel_requested{}`（管理员版带 `{"by":"admin"}`）、`interrupted{reason:"gateway_shutdown"}`。

**没有 SSE/NDJSON 流式端点**：增量文本先写库（`_stream_completion`，`:662-700`），客户端通过 `GET /v1/tasks/{id}` 或 `/events` 拉取。`output_delta` 在累积 ≥256 字符或距上次 ≥0.5s 时刷写（`:692-696`）。

### 1.4 管理用户更新模型

```python
class UpdateGatewayUserRequest(BaseModel):   # gateway/app/main.py:532-540
    display_name: str | None = Field(default=None, max_length=200)
    enabled: bool | None = None
    is_admin: bool | None = None
    permissions: list[str] | None = None
    max_concurrent_tasks: int | None = Field(default=None, ge=1, le=100)
    storage_quota_bytes: int | None = Field(default=None, ge=MAX_FILE_BYTES, le=10*1024**4)
```

### 1.5 状态码与错误体

| 状态 | 触发条件 | 响应体 |
| ---: | --- | --- |
| 400 | 文件缺失、`display_name` 为空、未知权限、无字段更新、文档格式/补丁非法 | `{"detail": "<中文>"}`（Gateway）；文档路由为 `{"error":{"code","message","details"}}` |
| 401 | 缺 token、token 无效、过期 | `{"detail": …}` + `WWW-Authenticate: Bearer` |
| 403 | 账户停用、缺权限、非管理员 | `{"detail": "账户缺少权限：xxx"}` 等 |
| 404 | 任务/文件/用户不存在 | `{"detail": …}` |
| 409 | 取消已结束任务、删除被运行中任务引用的文件、停用当前管理员 | `{"detail": …}` |
| 413 | 单文件超 `GATEWAY_MAX_FILE_MB`、账户存储配额不足 | `{"detail": …}` |
| 429 | 用户级每分钟请求/上传超限，或并发任务达配额 | `{"detail": …}` + `Retry-After`（限流 1–60s；并发固定 `15`） |
| 503 | OIDC 未配置 issuer/JWKS/audience；JWKS 拉取失败 | `{"detail": …}` |

错误体统一由 `http_exception_handler`（`gateway/app/main.py:1247-1262`）决定：若 `detail` 是含 `error` 的 dict（文档路由），原样透传；否则包成 `{"detail": ...}`。文档路由自己的处理器见 `server/doc_edit/app/main.py:314-319`，错误码集合为 `unauthorized | file_too_large | unsupported_format | patch_invalid | internal`（docstring `:34-46` 与 `_err` `:97-98`）。

安全响应头中间件（`:1229-1244`）对所有响应加 `X-Content-Type-Options: nosniff`、`X-Frame-Options: DENY`、`Referrer-Policy: no-referrer`、`Permissions-Policy`；`/v1/*` 与 `/admin` 额外 `Cache-Control: no-store`；`/admin` 追加 CSP。

### 1.6 独立 MCP Server 与 doc_edit 的 HTTP 面

| 服务 | 方法 | 路径 | 认证 | 响应 | 位置 |
| --- | --- | --- | --- | --- | --- |
| mcp_server | GET | `/health` | 无 | `{"status":"ok"}`；就绪检查失败时 `503 {"status":"unavailable"}` | `document_core/health.py:12-25`；装配 `mcp_server/app/main.py:427` |
| mcp_server | POST/GET/DELETE | `/mcp` | `Authorization: Bearer $MCP_API_TOKEN` | MCP JSON-RPC | `mcp_server/app/main.py:400-412` |
| mcp_server | GET | `/.well-known/oauth-protected-resource/mcp` | 无 | MCP SDK 自动生成 | 同上（由 SDK 挂载） |
| doc_edit 独立进程 | GET | `/v1/health` | 无 | `{ok, version:"0.4.1", formats[], conversions{}}` | `doc_edit/app/main.py:126-133` |

独立 mcp_server 的 `/health` 只返回可用性，不含文档、路径或令牌（`document_core/health.py:1-2`）。注意独立 doc_edit 的 `/v1/health` **不会**出现在 Gateway 上：Gateway 只 `include_router(document_router)`（`gateway/app/main.py:1776`），而 `/v1/health` 是定义在 `app` 而非 `router` 上（`doc_edit/app/main.py:126` vs `:324`）。

---

## 2. 鉴权与授权模型

### 2.1 模式与 token 校验（`server/gateway/app/auth.py`）

```python
class GatewayAuthenticator:                       # auth.py:28
    def __init__(self):                           # auth.py:35-53
        self.mode = os.getenv("GATEWAY_AUTH_MODE", "legacy")   # legacy|hybrid|oidc
    def authenticate(self, authorization: str | None) -> Principal   # auth.py:70
```

| 输入 | 行为 | 结果 Principal | 位置 |
| --- | --- | --- | --- |
| 无 `Authorization`、`legacy` 模式且未配置 `GATEWAY_API_TOKEN` | 直接放行（仅本机开发） | `subject="local-development"`, `auth_kind="local"`, `bootstrap_admin=True` | `auth.py:71-79` |
| 无 token（其他情况） | 401 + `WWW-Authenticate: Bearer` | — | `auth.py:80-84` |
| `Bearer <GATEWAY_API_TOKEN>`（`legacy`/`hybrid`） | `hmac.compare_digest` 常量时间比较 | `subject=GATEWAY_LEGACY_OWNER_SUB`（默认 `legacy-owner`），`auth_kind="legacy"`，`bootstrap_admin=GATEWAY_LEGACY_ADMIN`（默认仅 `legacy` 模式为真） | `auth.py:90-101` |
| `Bearer <RS256 JWT>`（`hybrid`/`oidc`） | PyJWKClient 校验签名；要求 `exp,iat,sub,iss`；`aud` 按 `GATEWAY_OIDC_REQUIRE_AUDIENCE`（默认 true） | `subject=sub`，`display_name=preferred_username/name/sub`，`scopes` 来自 `scope`（字符串空格分隔或数组），`auth_kind="oidc"`，`bootstrap_admin = sub ∈ GATEWAY_ADMIN_SUBS` | `auth.py:116-172` |
| JWT 过期 | 401 | — | `auth.py:137-142` |
| JWKS/网络异常 | 503 | — | `auth.py:149-153` |
| 非 `oidc` 模式下传 JWT | 401 `"Gateway Token 无效。"` | — | `auth.py:103-104` |

JWKS URL 未显式配置时由 issuer 推导：`{issuer}/.well-known/jwks.json`（`auth.py:47-49`）。`status()`（`auth.py:59-68`）把 mode、issuer、audience、`legacy_enabled`、`oidc_configured` 暴露给 `/health` 与 `/v1/admin/overview`。

### 2.2 授权：Gateway Entitlement（不是 scope）

AuthService 只负责身份；**能力/配额/管理员都来自 Gateway 自己的 `user_entitlements` 表**：

| 步骤 | 行为 | 位置 |
| --- | --- | --- |
| 首次登录自动开户 | `INSERT OR IGNORE`，默认权限 = `GATEWAY_DEFAULT_PERMISSIONS`（默认全部 7 项），默认并发 `2`，默认容量 `512 MB`（下限为单文件上限） | `gateway/app/main.py:378-429` |
| 账户停用 | 任何依赖 `_principal` 的请求返回 403 | `:432-439` |
| 权限不足 | `_authorize` 抛 403 `账户缺少权限：<permission>` | `:483-490` |
| 管理员 | 绕过权限位检查，但**仍计入限流** | `:487-489`、`:501-506` |
| 限流 | 每 `(subject, group)` 60 秒滑窗：`api` 默认 180、`upload` 默认 20 | `:450-480` |

权限常量（`:95-114`）：

| 权限 | 说明 |
| --- | --- |
| `gateway.use` | `/v1/capabilities`、MCP 基础访问 |
| `files.write` | 上传/删除文件；MCP 上传工具 |
| `tasks.create` / `tasks.read` / `tasks.cancel` | 长任务 |
| `documents.edit` | `/v1/documents/edit`、MCP `edit_document` |
| `documents.convert` | `/v1/documents/convert`、MCP `convert_document` |

能力→权限映射用于 `/v1/capabilities` 过滤（`:109-114`）：`long_tasks` 需 `files.write+tasks.create+tasks.read`，`document_edit`→`documents.edit`，`document_convert`→`documents.convert`，`document_mcp`→`gateway.use`。

文档 REST 的鉴权由 Gateway 覆盖 doc_edit 的依赖：`app.dependency_overrides[document_require_auth] = _document_auth`（`:1226`），实现按路径后缀选权限——`endswith("/convert")` 用 `documents.convert`，否则 `documents.edit`，且统一走 `upload` 限流组（`:509-515`）。doc_edit 自身 `require_auth` 是共享 token 比较（`doc_edit/app/main.py:78-95`），未配置 token 时放行（仅供本机）。

### 2.3 MCP 鉴权

| 环节 | 行为 | 位置 |
| --- | --- | --- |
| Token 解析 | `AUTH.authenticate("Bearer " + token)` → 开户 → 账户停用则拒绝 | `gateway/app/main.py:898-915` |
| Scope 映射 | 管理员 = 全部权限；否则 = 该账户 `permissions_json`；`client_id="expert-chat-{auth_kind}"` | 同上 |
| SDK 层 | `GatewayTokenVerifier.verify_token` 构造 `AccessToken(resource=resource_server_url, subject, scopes)` | `document_core/mcp_protocol.py:152-177` |
| 握手要求 | `AuthSettings(required_scopes=["gateway.use"], validate_token_resource=True)` | `mcp_protocol.py:234-239` |
| 每工具 scope | `_subject_with_scope("files.write" / "gateway.use" / "documents.edit" / "documents.convert")` | `mcp_protocol.py:180-187`，工具内 `:271,288,303,317,333,347,367,394,423,438,453,468` |
| 资源 scope | metadata/text/binary 均为 `gateway.use`，错误类型为 `ResourceError` | `mcp_protocol.py:438-473` |
| 独立服务器 | 单一共享 token；`hmac.compare_digest` 后返回固定 `subject="single-user"` 与 4 个 scope | `mcp_server/app/main.py:180-196` |

上游（LLM）不参与鉴权；Gateway 用自己的 `LLM_API_KEY` 出站（`gateway/app/main.py:640-644`）。

---

## 3. MCP 契约（工具 / 资源 / 传输）

### 3.1 传输与协议

| 项 | Gateway | 独立 mcp_server |
| --- | --- | --- |
| 路径 | `/mcp`（`streamable_http_path`） | `/mcp` |
| 传输 | MCP Streamable HTTP | MCP Streamable HTTP |
| `json_response` | `True` | `True` |
| 状态性 | 有 `session_manager.run()`（`gateway/app/main.py:1212`） | `stateless_http=True`（`mcp_server/app/main.py:403`） |
| 请求体上限 | `5 MiB`（`:1159`） | `2 MiB`（`:404`） |
| DNS rebinding 防护 | 由 `GATEWAY_MCP_ALLOWED_HOSTS/ORIGINS` 启用 | 默认 `MCP_ALLOWED_HOSTS=127.0.0.1:*,localhost:*,[::1]:*` |
| CORS | 仅当 `GATEWAY_MCP_ALLOWED_ORIGINS` 非空，暴露 `Mcp-Session-Id`、`MCP-Protocol-Version`（`:1165-1175`） | 仅 `MCP_ALLOWED_ORIGINS` |
| stdio | 不支持（服务器仅 HTTP）；客户端本地 stdio 见 `lib/domain/mcp/stdio_transport_io.dart` | 同左 |

服务端 SDK 为 `mcp==2.2.0`（`server/pyproject.toml`），协议版本集合 `2024-11-05`…`2026-07-28`（PyInstaller 内 `mcp_types/version.py:24-44`）。Flutter 客户端固定使用现代无状态信封 `2026-07-28`（`lib/domain/mcp/mcp_client.dart:10`）。

SDK 支持的 JSON-RPC 方法（`mcp_types/methods.py`）：`server/discover`、`tools/list`、`tools/call`、`resources/list`、`resources/read`、`resources/templates/list`、`prompts/list`、`prompts/get`、`completion/complete`、`subscriptions/listen`（2026-07-28）；旧版还含 `initialize`、`ping`、`logging/setLevel`、`resources/subscribe|unsubscribe`。App 实际只用 `server/discover`、`tools/list`、`tools/call`、`resources/read`。

### 3.2 工具（`server/document_core/mcp_protocol.py`）

**Gateway 挂载**（未传上传/删除回调）：`list_documents`、`inspect_document`、`edit_document`、`convert_document`（构造点 `gateway/app/main.py:1139-1153`）。
**独立 mcp_server**：额外 `begin_upload`、`append_upload`、`finish_upload`、`abort_upload`、`delete_document`（构造点 `mcp_server/app/main.py:379-398`）。

| 工具 | 参数（JSON Schema 摘录） | 成功返回 | 所需 scope | 位置 |
| --- | --- | --- | --- | --- |
| `begin_upload` | `filename: str[1,180]`、`mime_type: str[1,160]`、`size_bytes: int ≥1` | `{upload_id, offset:0, chunk_size_bytes}` | `files.write` | `mcp_protocol.py:263-278`；实现 `upload_store.py:105-134` |
| `append_upload` | `upload_id: str[1,96]`、`chunk_base64: str[1,1_500_000]`、`offset: int ≥0` | `{upload_id, offset, complete: bool}` | `files.write` | `:280-295`；`upload_store.py:136-173` |
| `finish_upload` | `upload_id: str[1,96]` | `CallToolResult`：文本 + `ResourceLink(binary)`，`structuredContent={message,file_id,filename,mime_type,size_bytes,created_at,resources{...}}` | `files.write` | `:297-309`；`upload_store.py:175-236` |
| `abort_upload` | `upload_id: str[1,96]` | `{upload_id, deleted: bool}` | `files.write` | `:311-322`；`upload_store.py:238-251` |
| `list_documents` | `limit: int[1,200] = 50` | `{documents: [StoredDocument.to_dict()]}` | `gateway.use` | `:324-335` |
| `inspect_document` | `file_id: str[1,96]`、`max_chars: int[1000,100_000] = 20000` | `{file_id,filename,mime_type,size_bytes,created_at,resources,text,text_chars,truncated}` | `gateway.use` | `:337-353` |
| `edit_document` | `file_id: str[1,96]`、`patch: DocumentPatchModel`、`output_filename: str≤180?` | `CallToolResult`（同上，`message` = `已生成修改后的文件“…”`） | `documents.edit` | `:355-380` |
| `convert_document` | `file_id: str[1,96]`、`target_format: DocumentFormat`、`output_filename?` | `CallToolResult` | `documents.convert` | `:382-405` |
| `delete_document` | `file_id: str[1,96]` | `{file_id, deleted: bool}` | `files.write` | `:407-428`（仅独立服务器） |

`StoredDocument.to_dict()`（`mcp_protocol.py:120-132`）：

```json
{"file_id","filename","mime_type","size_bytes","created_at",
 "resources":{"binary":"expert-chat://documents/{id}/binary",
              "text":"expert-chat://documents/{id}/text",
              "metadata":"expert-chat://documents/{id}/metadata"}}
```

### 3.3 DocumentPatchModel（MCP 入参）

```python
class DocumentPatchModel(BaseModel):              # mcp_protocol.py:80-88
    model_config = ConfigDict(extra="forbid")
    schema_version: Literal[1]
    format: Literal["xlsx","docx","pptx","txt","md","csv","tsv"]
    ops: list[DocumentOperation] = Field(min_length=1, max_length=200)
    output_filename: str | None = Field(default=None, max_length=180)
```

Op 判别联合（`mcp_protocol.py:26-77`，`extra="forbid"`）：

| op | 字段 | 约束 |
| --- | --- | --- |
| `set_cells` | `sheet?`, `cells: dict[str, CellValue]` | 1–5000 项 |
| `set_range` | `sheet?`, `start: A1`, `values: list[list[CellValue]]` | 非空 |
| `add_sheet` | `name` | 1–31 字符 |
| `ensure_sheet` | `name` | 1–31 字符 |
| `replace_text` | `find`, `replace=""`, `all=True` | `find` 非空 |
| `set_text` | `text` | ≤ 2 MiB |
| `set_shape_text` | `slide ≥1`, `shape ≥0`, `text` | |

按格式允许的 op 由 `operations._validate_patch` 再校验一次（`document_core/operations.py:210-219`），MCP schema 比 HTTP 层更严格（HTTP 的 `patch` 是自由 JSON）。

### 3.4 资源

| URI 模板 | MIME | 返回 | 位置 |
| --- | --- | --- | --- |
| `expert-chat://documents/{file_id}/metadata` | `application/json` | `StoredDocument.to_dict()` | `mcp_protocol.py:430-443` |
| `expert-chat://documents/{file_id}/text` | `text/plain` | 提取文本；超上限时截断并附 `…（资源内容已截断；原文共 N 字符）` | `:445-458`；Gateway 实现 `gateway/app/main.py:993-999` |
| `expert-chat://documents/{file_id}/binary` | `application/octet-stream` | 原始字节（blob） | `:460-473` |

文本上限：Gateway `GATEWAY_MCP_RESOURCE_MAX_CHARS`（默认 200000，`:85-88`）；独立服务器 `MCP_RESOURCE_MAX_CHARS`（默认 200000，`mcp_server/app/main.py:41-44`）。

---

## 4. 上传 / 附件存储契约

### 4.1 独立 mcp_server（当前主链路）

| 项 | 值 | 位置 |
| --- | --- | --- |
| 数据根 | `MCP_DATA_DIR`（默认 `./mcp_data`，绝对化） | `mcp_server/app/main.py:36` |
| 文档目录 | `<DATA_DIR>/documents` | `:37` |
| 上传暂存 | `<DATA_DIR>/uploads` | `:38` |
| 数据库 | `<DATA_DIR>/documents.sqlite3`（WAL、`synchronous=FULL`、外键开） | `:39`、`:108-123` |
| 上传 ID | `upload_<uuid4hex>`（必须匹配 `^upload_[0-9a-f]{32}$` 才能落盘） | `upload_store.py:58-62`、`:111` |
| 暂存文件 | `<uploads>/<upload_id>.part` | `:112` |
| 文档 ID | `file_<uuid4hex>`，目标 `<documents>/<file_id><小写扩展名>` | `:61-62`、`:320,346` |
| 分块 | 1 MiB/块，Base64 分块，单块 base64 长 ≤ `ceil((1MiB+2)/3)*4` | `:53`、`:137-143` |
| 单文件上限 | `MCP_MAX_FILE_MB`（默认 50） | `mcp_server/app/main.py:40` |
| 允许扩展名 | `.pdf .xlsx .docx .pptx .txt .md .csv .tsv .json` | `:50-52` |
| 文件名规则 | 非空、非 `.`/`..`、无 `/` `\`、无 `..`、无控制字符、≤180 | `:126-144` |
| 提交语义 | `finish` 先复制（非移动）到稳定目标并 `fsync`，再在同一事务写 `documents` + `upload_receipts`，最后删暂存 | `upload_store.py:175-236` |
| 幂等 | 相同 `upload_id` 重复 `finish` 返回同一文档（回执表） | `:178-187` |
| 恢复 | `recover()`：截断未提交尾部、删除过期会话/回执、清理无引用的 `upload_*.part`；启动时执行，`begin` 中最多每 900 秒一次 | `:64-103`、`mcp_server/app/main.py:378`、`upload_store.py:109-110` |
| 保留期 | `MCP_UPLOAD_RETENTION_HOURS`（默认 24，最小 1）；**正式文档不自动删除** | `mcp_server/app/main.py:252` |
| 写失败策略 | 回滚时删除目标文件；提交后删除暂存失败只记录，启动时重试 | `upload_store.py:232-235` |

### 4.2 Gateway（兼容链路）

| 项 | 值 | 位置 |
| --- | --- | --- |
| 数据根 | `GATEWAY_DATA_DIR`（默认 `./data`） | `gateway/app/main.py:56` |
| 上传目录 | `<DATA_DIR>/uploads` | `:57` |
| 数据库 | `<DATA_DIR>/gateway.sqlite3` | `:58` |
| 文件 ID | `file_<uuid4hex>` | `:1340` |
| 落盘名 | `<file_id><原扩展名，截断至 16 字符>` | `:1341-1342` |
| 单文件上限 | `GATEWAY_MAX_FILE_MB`（默认 50），流式写入，超限即 `413` 并删除半成品 | `:62`、`:1344-1352` |
| 容量配额 | 每账户 `storage_quota_bytes`（默认 512 MB，可在 admin 调）；以 `BEGIN IMMEDIATE` 原子校验后插入 | `:70-73`、`:1354-1378` |
| 删除保护 | 有 `queued/running` 任务引用该 `file_id` 时 `409` | `:1402-1408` |
| 任务保留 | `GATEWAY_TASK_RETENTION_DAYS`（默认 30，0 = 不清理），仅删除终态任务，事件随外键级联 | `:65`、`:326-346` |
| 清理周期 | `GATEWAY_CLEANUP_INTERVAL_SECONDS`（默认 21600，最小 60） | `:66-68` |
| 文件表 | `files(id, owner_sub, name, mime_type, size_bytes, path, created_at)` | `:227-235` |
| MCP 产物 | 编辑/转换输出为**新文件**，`file_id = 输出文件名的第一段`，受单文件上限与账户配额约束 | `:1008-1070` |

所有查询都以 `id + owner_sub` 双条件限定（文件、任务、事件、取消），`client_request_id` 仅在 `(owner_sub, client_request_id)` 部分唯一索引内幂等（`:307-312`）。

---

## 5. document_core：提取 / 操作 / 运行时 API

### 5.1 函数签名

| 函数 | 签名 | 位置 |
| --- | --- | --- |
| `extract_text` | `def extract_text(path: Path, name: str) -> str` | `document_core/extraction.py:8` |
| `extract_document_text` | `def extract_document_text(path, original_name)` | `document_core/runtime.py:165-166` |
| `edit_document_path` | `def edit_document_path(in_path: Path, out_path: Path, source_name: str, patch_obj: Any) -> DocumentOutput` | `document_core/operations.py:83-88` |
| `convert_document_path` | `def convert_document_path(in_path: Path, out_path: Path, source_name: str, target_format: str, output_filename: str | None = None) -> DocumentOutput` | `document_core/operations.py:126-132` |
| `run_document_job` | `def run_document_job(operation, *arguments, timeout_seconds=None)` | `document_core/runtime.py:123` |
| `validate_input` | `def validate_input(path: Path, name: str) -> None` | `document_core/limits.py:19` |
| `validate_workbook` | `def validate_workbook(workbook) -> None` | `document_core/limits.py:46` |
| `DocumentOperationError` | `__init__(self, code: str, message: str)`，继承 `ValueError` | `operations.py:57-61` |
| `DocumentLimitError` | 继承 `ValueError` | `limits.py:15-16` |
| `DocumentOutput` | `@dataclass(frozen=True) filename: str; media_type: str` | `operations.py:51-54` |

`runtime.py` 的三个公开函数是 `operations` 的**进程隔离包装**：spawn 子进程 + 墙钟超时 + 内存上限（POSIX `RLIMIT_AS/RLIMIT_CPU`，Windows Job Object）+ 全局 2 槽信号量（`runtime.py:12,15-87,123-184`）。并发槽占满时抛 `DocumentOperationError("service_busy", …)`（`:132-133`）。

### 5.2 预算（`document_core/limits.py` + `operations.py`）

| 常量 | 值 | 位置 |
| --- | --- | --- |
| 单输入文件 | 50 MiB | `limits.py:6` |
| Office 展开总量 | 64 MiB | `limits.py:7` |
| 单 ZIP 条目 | 32 MiB | `limits.py:8` |
| ZIP 条目数 | 2048 | `limits.py:9` |
| PDF 页 / PPTX 幻灯片 | 500 | `limits.py:10` |
| 表格单元格范围 | 250 000 | `limits.py:11` |
| 提取文本 | 2 MiB 字符 | `limits.py:12`（用于 `extraction.MAX_TEXT_CHARS`） |
| `ops` 条数 | 200 | `operations.py:20` |
| 单 op 单元格数 | 5000 | `operations.py:21` |
| `set_text` 单条 | 2 097 152 字符 | `operations.py:22` |
| patch JSON | 4 MiB（`json.loads` 之前拒绝） | `operations.py:24` |
| 文本结果总长 | 2 097 152 字符 | `operations.py:26` |
| 运行时超时 | `DOCUMENT_TIMEOUT_SECONDS` 默认 30，夹在 1–120 | `runtime.py:127-130` |
| 运行时内存 | `DOCUMENT_MEMORY_MB` 默认 512，夹在 128–2048 | `runtime.py:131` |

ZIP 预检还会拒绝：重名条目、加密标志位（`flag_bits & 1`）、单条目过大、低压缩率高膨胀（`compress_size < 65536` 且 `file_size > compress_size*1000`）——`limits.py:29-41`。

### 5.3 操作名与可用格式（Flutter 客户端可直接使用的集合）

| `format` | 允许的 `op` | 位置 |
| --- | --- | --- |
| `xlsx` | `set_cells` / `set_range` / `add_sheet` / `ensure_sheet` | `operations.py:212` |
| `docx` | `replace_text` | `:213` |
| `pptx` | `set_shape_text` | `:214` |
| `txt` / `md` / `csv` / `tsv` | `replace_text` / `set_text` | `:215-218` |

语义细节：

- `set_cells` 缺省 sheet 为第一张，地址正则 `^[A-Z]{1,3}[1-9][0-9]{0,6}$`（`operations.py:27,464-470`）。
- `add_sheet` 同名直接报错；`ensure_sheet` 存在则跳过（`operations.py:284-292`）。
- `docx replace_text` 按段落文本节点（含超链接内 run）匹配，只改命中的文本节点，保留 run 属性/图形/超链接（`:343-376`）。
- `pptx set_shape_text` 的 `shape` 是“该页 `has_text_frame` 的 shape”序号，从 0 起（`:440-461`）。
- 文本族按 UTF-8 读写，读入时去 BOM，失败回退 `gb18030`（`:379-393`）；`replace_text` 在扩大替换前预估结果长度并拒绝超限（`:411-420`）。
- 转换矩阵 `CONVERSIONS`（`operations.py:31-39`），与 Flutter `lib/domain/document/document_convert.dart:12-20` 完全一致：

```text
txt  → txt md docx csv tsv        md   → md txt docx
csv  → csv tsv txt md xlsx        tsv  → tsv csv txt md xlsx
xlsx → xlsx csv tsv txt md        docx → docx txt md
pptx → pptx txt md
```

### 5.4 错误码（三处入口共用）

| code | 含义 | 产生点 |
| --- | --- | --- |
| `unsupported_format` | 扩展名/目标格式/转换方向不支持 | `operations.py:94-97,144-154` |
| `patch_invalid` | patch 结构、地址、类型、长度非法；或空文件 | `operations.py:99-119`；`doc_edit/app/main.py:164-185` |
| `resource_limit` | 超时、超内存、超展开/页数/单元格/文本预算、进程中断 | `runtime.py:146-153`；`limits.py` 经 worker 映射 `:110-111` |
| `service_busy` | 2 个文档作业槽已满 | `runtime.py:132-133` |
| `invalid_document` | 第三方解析器抛出的未知异常（对外统一文案） | `runtime.py:112-117` |
| `file_too_large` | HTTP multipart 超限 | `doc_edit/app/main.py:113-121` |
| `unauthorized` | doc_edit 独立进程 token 不匹配 | `doc_edit/app/main.py:84-94` |
| `internal` | 其余服务端异常 | `doc_edit/app/main.py:202-206,217-222` |

注意 `resource_limit` 在 worker 内由 `DocumentLimitError` 映射（`runtime.py:110-111`），而**直接调用** `edit_document_path`（非 runtime 包装）时 `DocumentLimitError` 会向上冒泡，HTTP 层会落到 `500 internal`。

---

## 6. 部署契约

### 6.1 环境变量（含默认值）

**Gateway**（`server/gateway/app/main.py:56-108`、`gateway/app/auth.py:36-52`）

| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `GATEWAY_DATA_DIR` | `./data` | SQLite / uploads / 临时目录 |
| `GATEWAY_AUTH_MODE` | `legacy` | `legacy`/`hybrid`/`oidc`，其他值启动即 `RuntimeError` |
| `GATEWAY_API_TOKEN` | 空 | 旧客户端迁移 token |
| `GATEWAY_LEGACY_OWNER_SUB` | `legacy-owner` | 旧 token 对应的 `sub` |
| `GATEWAY_LEGACY_ADMIN` | `legacy` 模式下 `true` | 旧 token 是否管理员 |
| `GATEWAY_OIDC_ISSUER` | 空 | 必须精确匹配 JWT `iss` |
| `GATEWAY_OIDC_AUDIENCE` | 空 | 期望 `aud` |
| `GATEWAY_OIDC_REQUIRE_AUDIENCE` | `true` | 关闭后不校验 audience |
| `GATEWAY_OIDC_JWKS_URL` | `{issuer}/.well-known/jwks.json` | JWKS 地址 |
| `GATEWAY_ADMIN_SUBS` | 空 | 逗号分隔的初始管理员 `sub` |
| `GATEWAY_DEFAULT_PERMISSIONS` | 全部 7 项 | 新账户默认权限 |
| `GATEWAY_DEFAULT_STORAGE_MB` | `512` | 新账户容量（下限 = 单文件上限） |
| `GATEWAY_DEFAULT_CONCURRENT_TASKS` | `2` | 新账户并发任务 |
| `GATEWAY_RATE_LIMIT_REQUESTS` | `180` | 每用户每分钟普通请求（最小 10） |
| `GATEWAY_RATE_LIMIT_UPLOADS` | `20` | 每用户每分钟上传（最小 1） |
| `GATEWAY_MAX_FILE_MB` | `50` | 单文件上限 |
| `GATEWAY_CHUNK_CHARS` | `12000` | 长任务分段字符数（最小 2000） |
| `GATEWAY_CONCURRENCY` | `2` | 全局 Worker 并发 |
| `GATEWAY_TASK_RETENTION_DAYS` | `30` | 终态任务保留；`0` 关闭清理 |
| `GATEWAY_CLEANUP_INTERVAL_SECONDS` | `21600` | 清理周期（最小 60） |
| `GATEWAY_MCP_PUBLIC_URL` | `http://127.0.0.1:8790/mcp` | MCP 资源 URL（生产必须 HTTPS） |
| `GATEWAY_MCP_ISSUER` | `GATEWAY_OIDC_ISSUER` 或本机地址 | Protected Resource Metadata 的授权服务器 |
| `GATEWAY_MCP_ALLOWED_HOSTS` | 空 | 逗号分隔 Host 白名单，非空才启用 rebinding 防护 |
| `GATEWAY_MCP_ALLOWED_ORIGINS` | 空 | 逗号分隔 Origin，同时启用 CORS |
| `GATEWAY_MCP_RESOURCE_MAX_CHARS` | `200000` | 文本 Resource 上限（最小 10000） |
| `LLM_BASE_URL` | 空 | 上游兼容 Base URL（自动补 `/chat/completions`） |
| `LLM_API_KEY` | 空 | 上游密钥（仅服务端保存） |
| `LLM_MODEL` | 空 | 长任务默认模型 |

**独立 mcp_server**（`mcp_server/app/main.py:36-47,252,395`、`document_core/runtime.py:129-131`）

| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `MCP_DATA_DIR` | `./mcp_data` | 数据根 |
| `MCP_API_TOKEN` | 空 | 共享 Bearer；为空时所有受保护请求被拒；启动器首次运行会自动生成并写入 `mcp.env` |
| `MCP_HOST` / `MCP_PORT` | `127.0.0.1` / `8790` | 启动器 CLI 参数 |
| `MCP_PUBLIC_URL` | `http://127.0.0.1:8790/mcp` | 资源服务器 URL |
| `MCP_ISSUER` | `PUBLIC_URL` 的 origin | Protected Resource Metadata issuer |
| `MCP_MAX_FILE_MB` | `50` | 单文件上限 |
| `MCP_RESOURCE_MAX_CHARS` | `200000` | 文本 Resource 上限（最小 1000） |
| `MCP_UPLOAD_RETENTION_HOURS` | `24` | 暂存上传/回执保留（最小 1） |
| `MCP_ALLOWED_HOSTS` | `127.0.0.1:*,localhost:*,[::1]:*` | Host 白名单 |
| `MCP_ALLOWED_ORIGINS` | 空 | 浏览器型客户端 Origin |
| `DOCUMENT_TIMEOUT_SECONDS` | `30` | 文档作业墙钟超时（1–120） |
| `DOCUMENT_MEMORY_MB` | `512` | 文档作业内存上限（128–2048） |

**doc_edit**（`doc_edit/app/main.py:50-75`）：`GATEWAY_API_TOKEN`（或旧 `DOC_API_TOKEN`，空 = 放行）、`GATEWAY_MAX_FILE_MB`（或旧 `MAX_UPLOAD_MB`，默认 20）、`TEMP_DIR`（或 `GATEWAY_DATA_DIR/document_jobs`，否则系统临时目录 `expert_chat_doc_edit`）。

### 6.2 端口、容器与健康检查

| 服务 | 镜像 / 启动 | 端口 | 用户 | 健康检查 |
| --- | --- | --- | ---: | --- |
| Gateway | `gateway/Dockerfile:12` | 8790（`--workers 1`） | root | `deploy.sh:60-72` 轮询 `/health` |
| mcp_server | `mcp_server/Dockerfile:15` | 8790（`--workers 1`） | UID 10001 | `Dockerfile:12` 每 30s 请求 `/health` |
| doc_edit | `doc_edit/Dockerfile:9` | 8787 | root | 无 |
| authservice frontend | `compose.yml:53` | `127.0.0.1:8080` | — | 无 |
| authservice backend | `compose.yml:21-44` | 8080（仅内网） | — | `depends_on db: service_healthy` |
| PostgreSQL | `postgres:18.4-alpine`，`mem_limit 640m`、`cpus 0.75`、`pids_limit 128` | 5432（内网） | — | `pg_isready` 每 5s |
| Nginx | `install-edge.sh` | 80/443 | — | — |

Gateway 容器限制（`deploy.sh:43-55`）：`--cpus 1 --memory 1536m --pids-limit 256`，日志 `local`，10m×3。`deploy.sh` 顺序：在线备份 SQLite + env → 补默认 env 项 → 停旧容器并改名保留 → 启新容器 → 健康检查 + `/v1/capabilities` 校验 → 失败自动回滚（`:18-83`）。默认只绑定 `127.0.0.1`，可用 `GATEWAY_BIND_ADDRESS` 覆盖（`:6-8`）。

### 6.3 Nginx 路由与限流（`server/edge/nginx-expert-chat.conf`）

| 位置 | 上游 | 限流 | 备注 |
| --- | --- | --- | --- |
| `:80 /` | — | — | `308 https://$host$request_uri`；`/.well-known/acme-challenge/` 例外 |
| `/gateway` | — | — | `308 /gateway/` |
| `= /gateway/v1/files` | `127.0.0.1:8790/v1/files` | `expert_upload` 12r/m，burst 4 | `proxy_request_buffering off`，`proxy_buffering off` |
| `^~ /gateway/` | `127.0.0.1:8790/` | `expert_general` 30r/s，burst 80 | 尾部斜杠剥离前缀 |
| `= /api/v1/auth/login` | `@authservice` `127.0.0.1:8080` | `expert_login` 12r/m，burst 5 | |
| `= /api/v1/auth/register` | 同上 | `expert_login`，burst 3 | |
| `= /connect/token` | 同上 | `expert_token` 120r/m，burst 20 | |
| `/` | 同上 | `expert_general`，burst 80 | AuthService 前端 |
| `@authservice` | `127.0.0.1:8080` | — | connect 10s / send 60s / read 60s |

全局：`client_max_body_size 55m`（`:32`）、TLS 1.2/1.3、HSTS 1 年、`server_tokens off`、10 分钟读写超时（`:50-52,64-66`）。`install-edge.sh` 先装仅 ACME 的 HTTP 配置 → 签发 short-lived IP 证书 → 切完整反代 → 安装每日 03:27/15:27 续期 timer 与 reload hook（`:8-58`）。

### 6.4 AuthService 与 OIDC 契约

`compose.yml` 三个服务（`db` / `backend` / `frontend`），密钥以 Docker secrets 挂载 `jwt_private`、`jwt_public`（`:59-64`）；后端环境含 `ConnectionStrings__DefaultConnection`、`Jwt__*`、`Oidc__EncryptionKey`、`Admin__BootstrapUsername` 与可选 GitHub/Google/Resend（`:30-42`）。

`.env.example`（`server/authservice/.env.example:1-18`）要求 `DB_PASSWORD`、`JWT_ISSUER`、`JWT_AUDIENCE`、`OIDC_ENCRYPTION_KEY`、`ADMIN_BOOTSTRAP_USERNAME`、两个镜像标签与三个 registry。

Expert Chat 的 OIDC 注册参数（`provision-expert-chat.sh:55-66`）：

```text
clientId       expert-chat
type           public（无 secret，PKCE）
redirectUris   expertchat://auth/callback
               https://125.208.22.148/gateway/admin
scopes         openid profile email offline_access
```

补丁 `expert-chat.patch` 只做两件事：给 access token 设置 `resources = clientId`（作为 `aud`），以及允许 public+PKCE 客户端使用私有 URI scheme（confidential 仍拒绝）与非 loopback HTTP（`expert-chat.patch:8-13,48-83`）。`bootstrap.sh` 幂等 apply 补丁、生成 RSA/DB/OIDC 密钥、构建前后端（`:7-66`）；`provision-expert-chat.sh` 用 AuthService 的 `POST /api/v1/auth/register`、`POST /api/v1/auth/login`、`POST|PUT /api/v1/admin/oidc-clients[...]` 完成开户与客户端注册（`:28-97`）；`smoke-oidc.sh` 走完整 Authorization Code + PKCE → `/connect/token` → `/gateway/v1/me` + `/gateway/v1/admin/overview` 并断言 `sub`/`aud`/`auth_kind`（`:21-94`）。

---

## 7. 与 Flutter 客户端交叉核对

### 7.1 App 实际使用的服务端接口

| App 侧调用点 | 目标 | 服务端契约 | 是否匹配 |
| --- | --- | --- | --- |
| `McpClient._request`（`lib/domain/mcp/mcp_client.dart:323-440`） | `POST {baseUrl}/mcp`，`server/discover` / `tools/list` / `tools/call` / `resources/read` | MCP Streamable HTTP | ✅ |
| 请求头（`mcp_client.dart:376-384`） | `Authorization: Bearer`、`MCP-Protocol-Version: 2026-07-28`、`Mcp-Method`、`Mcp-Name`、`Accept: application/json, text/event-stream` | SDK 支持 | ✅ |
| `DocumentServiceClient._upload`（`document_service_client.dart:270-331`） | `begin_upload` → 1 MiB `append_upload` → `finish_upload`，失败时 `abort_upload` | `mcp_protocol.py:263-322`、`upload_store.py` | ✅（仅独立服务器暴露） |
| `DocumentServiceClient.edit`（`:42-86`） | `edit_document{file_id, patch, output_filename?}` + 读 `resources.binary` | `mcp_protocol.py:355-380` | ✅ |
| `DocumentServiceClient.convert`（`:206-252`） | `convert_document{file_id, target_format, output_filename?}` | `:382-405` | ✅ |
| `DocumentToolExecutor.callMcp`（`lib/domain/tools/document_tool_executor.dart:44-140`） | 任意已发现工具 → `tools/call`，若 `structuredContent.resources.binary` 存在则下载 | 通用 | ✅ |
| `LongTaskGatewayClient`（`lib/domain/llm/long_task_gateway_client.dart:59-240`） | `POST /v1/files`、`DELETE /v1/files/{id}`、`POST /v1/tasks`、`GET /v1/tasks/{id}`、`POST /v1/tasks/{id}/cancel` | `gateway/app/main.py:1334-1553` | ✅ 仅对 Gateway 部署有效 |
| 设置页“测试连接”（`lib/features/settings/settings_page.dart:183-193`） | `server/discover` + `tools/list`，写入 `capabilities`/`mcpTools` | MCP | ✅ |

App **不调用**：`/health`、`/v1/health`、`/v1/capabilities`、`/v1/me`、`/v1/tasks/{id}/events`、`/v1/documents/edit`、`/v1/documents/convert`、`/admin*`、`/v1/admin/*`。这些仍是服务端公开契约，供管理页、部署脚本与第三方 MCP Host 使用。

### 7.2 差异与注意点

| 项 | 客户端 | 服务端 | 影响 |
| --- | --- | --- | --- |
| 长任务能力发现 | `GatewayClient.discover` 只从工具集合推导 `document_edit`/`document_convert`，**从不注入 `long_tasks`**（`lib/domain/gateway/gateway_client.dart:55-66`；测试 `test/gateway_client_test.dart:26`） | Gateway `/v1/capabilities` 会返回 `long_tasks`，但 App 不调用它 | 连接 MCP Server 后 `supportsLongTasks` 恒为 false，长任务入口被禁用（`lib/state/chat/turns.dart:179`） |
| `inspect_document` | 标记为 client-adapted，**本地**生成描述，不发给服务器（`lib/domain/mcp/mcp_host_tools.dart:52-56`；`document_tool_executor.dart:162-201`） | 两个服务器都暴露该工具 | 服务器实现仍可被第三方 Host 使用；App 的模型永远看不到该工具 |
| 上传工具可见性 | `begin/append/finish/abort` 列为内部工具，不暴露给模型（`mcp_host_tools.dart:45-50`） | 仅独立服务器有 | Gateway 部署下 App 无法上传文档（MCP 侧无 `POST /v1/files` 替代路径） |
| MCP 请求体上限 | 1 MiB 分块 → base64 约 1.4 MB | Gateway 5 MiB；独立 2 MiB | 单块可过；接近 2 MiB 时余量较小 |
| `truncated` 语义 | 读取 `truncated` 判断能否 `set_text` | Gateway `len(text) > len(preview)`；独立 `len(preview) < len(text)` | 等价 |
| 协议版本 | 固定 `2026-07-28`（`mcp_client.dart:10`） | `mcp==2.2.0` 支持 | ✅；旧版 SDK 会协商失败 |
| 本地 stdio | 支持用户自定义本地 MCP（`stdio_transport_io.dart`，使用 `initialize` + `2025-11-25`） | 服务端仅 HTTP | 本地 MCP 是 App 能力，不属于 server 契约 |
| 补丁限制 | `maxOps=200`、`maxCellsPerOp=5000`、`maxOutputFilenameLength=180`、`maxSetTextChars=2 MiB`、`maxPatchJsonBytes=4 MiB`（`lib/domain/document/document_patch.dart:16-49`） | 完全一致（`operations.py:20-26`） | ✅ |
| 转换矩阵 | `document_convert.dart:12-20` | `operations.py:31-39` | ✅ 逐项一致 |
| 默认地址 | `http://127.0.0.1:8790`（`lib/data/gateway_config.dart:162`） | mcp_server 默认同端口 | ✅；`doc_edit` 的 8787 未被 App 使用 |
| 上传专用地址 | `uploadBaseUrl` 可独立配置，失败回退主地址（`long_task_gateway_client.dart:76-104`） | Gateway 无独立上传服务 | 配置后仅在 Gateway 场景有意义 |
| 413 语义 | 统一提示“文件超过 Gateway 限制”（`:318`） | 413 也用于**账户配额不足** | 提示文案可能误导 |
| 事件端点 | 只轮询 `GET /v1/tasks/{id}` 快照，忽略 `last_event_id` 之外的 `/events`（`long_task_runner.dart:224-260`） | `/events` 提供增量事件且带 `next_after` | 契约冗余但无冲突；无 SSE |

---

## 8. 耦合与歧义（事实记录）

1. **两套文档 MCP 实现并存**：Gateway 复用 `files` 表并只挂 4 个工具（`gateway/app/main.py:1139-1153`），独立 mcp_server 用 `documents`/`uploads`/`upload_receipts` 三表并挂 9 个工具（`mcp_server/app/main.py:379-398`）。两者的 `file_id` 命名相同（`file_<hex>`）但存储互不相通，客户端无法在两者间迁移。
2. **长任务能力实际上不可通过 MCP 发现**：只有 Gateway 的 `/v1/capabilities` 报告 `long_tasks`，而 App 已改用 MCP `tools/list` 推导能力（`gateway_client.dart:41-87`），因此 `supportsLongTasks` 在 MCP 模式下恒 false。文档 `docs/gateway-architecture.md:3` 已声明 Gateway 为兼容模式。
3. **`inspect_document` 三处定义不同**：MCP 工具（服务器实现）、App 本地 tool（`document_tool_executor.dart:162`）、`docs/document-edit-contract.md:17` 中的“可选预检”。App 模型只会触发本地版本。
4. **doc_edit 的 `/v1/health` 只在独立进程存在**：Gateway 只挂 router（`gateway/app/main.py:1776`），因此 `/v1/health` 在 Gateway 上由上 Gateway 自己的路由提供（`:1277`），两者字段不同（doc_edit 版含 `formats`/`conversions`）。
5. **`resource_limit` 的双重来源**：经 `run_document_job` 包装时是 `DocumentOperationError`；直接调用 `operations` 时是 `DocumentLimitError`，HTTP 层会回 `500 internal`（`doc_edit/app/main.py:202-206`）。所有 HTTP 入口均走 `runtime`，此差异仅影响库调用者。
6. **MCP 请求体上限不一致**：Gateway 5 MiB（`gateway/app/main.py:1159`）vs 独立 2 MiB（`mcp_server/app/main.py:404`），同一客户端分块策略对两者余量不同。
7. **`GATEWAY_AUTH_MODE=legacy` 且未设 token 时无鉴权**：任何能访问 8790 的请求都会以获得 `bootstrap_admin=True` 的 `local-development` 身份执行（`auth.py:71-79`）。容器部署必须显式配置 token（`deploy.sh:74-76` 会用它做能力校验）。
8. **`/v1/files` 落盘扩展名被截断至 16 字符**（`gateway/app/main.py:1341`），而 MCP 上传保留完整小写扩展名（`upload_store.py:62`）；超长扩展名文件在 Gateway 侧可能被 `extraction` 视为文本族。
9. **删除与并发**：Gateway 删除文件先检查活动任务引用再删（`:1402-1413`），但不是同一事务；极端竞态下任务可能在删除后读到不存在的文件并 `failed`。MCP 侧 `delete_document` 无此保护（`mcp_server/app/main.py:364-374`）。
10. **文档 MCP 的 `validate_token_resource=True`**（`mcp_protocol.py:238`）要求 token 的 `resource` 与 `resource_server_url` 一致；生产若 `GATEWAY_MCP_PUBLIC_URL` 与实际访问地址不同，MCP 握手会被拒。
11. **无模型白名单**：`CreateTaskRequest.model` 与 `LLM_MODEL` 均不做枚举校验（`gateway/app/main.py:775-777`），只要求非空；也没有上游重试，只有 `httpx` 超时（300s 非流式 / 600s 流式，connect 30s，`:647-672`）。
12. **限流维度是进程内内存**：`_rate_windows` 为进程字典（`:179-185,450-480`），多 worker 部署会放大实际配额；`deploy.sh` 与 README 均要求 `--workers 1`。
