# Expert Chat · 双端 UI 可点原型

依据 `docs/interfaces/README.md` 与 `06-app-shell-and-ui.md` 重新设计，覆盖手机与桌面端。视觉参考 Claude 的温暖编辑式风格：奶油色背景、陶橙点缀、衬线正文、低对比用户气泡、无阴影输入框与舒展留白；细线小图标保持 Flutter 小屏可读性。

## 打开

```powershell
start design/ui-wireframe/index.html
```

无需联网或构建；字体使用系统字体，图标全部内联为 SVG。

## 设备与导航

- 页面右上角切换「桌面 / 手机」，月亮按钮切换明暗主题。
- 桌面：会话侧栏 + 居中阅读区；会话信息与搜索结果使用右侧辅助面板。
- 手机：侧栏变为抽屉，底部保持「会话 / 工具 / 设置」三项，与 Flutter `ShellTab.navigation` 一致。
- 学习、创作与科研终端从工具页进入，符合当前应用导航契约。

## 可点路径

- 会话：展开思考链、打开搜索结果、查看会话信息、添加附件提示、发送模拟消息。
- 深度思考：开关与「轻量 / 标准 / 深入」三档强度。
- 智能搜索：「自动 / 快速搜索 / 深入检索 / 关闭」四种策略；来源摘要可打开结果面板。
- 工具：功能开关、学习空间、创作中心、科研终端、资料入口。
- 创作：开始、角色、世界书三个页签。
- 设置：模型、能力、外观、数据四个分类；支持主题色与明暗模式预览。
- 快捷键：`Ctrl/Cmd + N` 新建会话，`Ctrl/Cmd + K` 搜索，`Esc` 关闭弹层。

## 设计参考

思考与搜索的交互结构参考 [deepseek-ai/chat-demo](https://github.com/deepseek-ai/chat-demo)：思考正文、搜索、网页阅读和来源按时间线呈现，来源摘要打开结果面板。颜色、排版与组件样式为本项目重新设计，并非直接复制。

后续 Flutter 实现可复用现有 `AppShell`、`ChatPage`、`ChatComposer`、`ThinkingPanel` 与 `ChatWorkspaceSidebar`，无需改变接口契约。
