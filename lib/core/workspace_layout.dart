/// Breakpoints and pane defaults for adaptive workspace chrome.
abstract final class WorkspaceBreakpoints {
  /// History as side panel (else drawer).
  static const double dualPane = 840;

  /// Optional tools / story panel on the right.
  static const double triplePane = 1200;

  /// Shell uses its unified desktop sidebar instead of the bottom bar.
  static const double shellRail = 840;
}

abstract final class WorkspacePaneDefaults {
  /// Design §08: the conversation sidebar is 208px, collapsible to 56px.
  static const double historyWidth = 208;
  static const double historyCollapsed = 56;
  static const double toolsWidth = 340;
  static const double historyMin = 180;
  static const double historyMax = 360;
  static const double toolsMin = 280;
  static const double toolsMax = 480;
}
