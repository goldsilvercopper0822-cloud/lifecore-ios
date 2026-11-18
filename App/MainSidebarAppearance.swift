import Foundation

enum MainSidebarAppearance {
    // Style the existing controls so host-provided entries, actions and counts keep working.
    static let css = """
    body > .sidebar {
      --lc-menu-bg: #f2f2f7;
      --lc-menu-text: #1c1c1e;
      --lc-menu-secondary: #5c5c63;
      --lc-menu-divider: rgba(60,60,67,.19);
      --lc-menu-selected: rgba(0,122,255,.13);
      --lc-menu-accent: #0059bc;
      color: var(--lc-menu-text) !important;
      background: var(--lc-menu-bg) !important;
      border-inline-end: 1px solid var(--lc-menu-divider);
      font-family: -apple-system, BlinkMacSystemFont, sans-serif;
    }
    @media (prefers-color-scheme: dark) {
      body > .sidebar {
        --lc-menu-bg: #1c1c1e;
        --lc-menu-text: #f2f2f7;
        --lc-menu-secondary: #aeaeb2;
        --lc-menu-divider: rgba(235,235,245,.18);
        --lc-menu-selected: rgba(10,132,255,.23);
        --lc-menu-accent: #72b5ff;
      }
    }
    body > .sidebar .brand,
    body > .sidebar .brand strong {
      color: var(--lc-menu-text) !important;
    }
    body > .sidebar .brand span {
      color: var(--lc-menu-secondary) !important;
    }
    body > .sidebar hr {
      border-color: var(--lc-menu-divider);
    }
    body > .sidebar .nav-item {
      box-sizing: border-box;
      min-height: 44px;
      padding: 9px 12px;
      border-radius: 10px;
      border-color: transparent !important;
      color: var(--lc-menu-text) !important;
      background: transparent !important;
      text-decoration: none;
      text-align: start;
      font: 500 15px/1.35 -apple-system, BlinkMacSystemFont, sans-serif;
    }
    body > .sidebar .nav-item:is(.active,[aria-current="page"],[aria-selected="true"]) {
      color: var(--lc-menu-accent) !important;
      background: var(--lc-menu-selected) !important;
      font-weight: 600;
    }
    @media (hover: hover) {
      body > .sidebar .nav-item:hover {
        background: var(--lc-menu-selected) !important;
      }
    }
    body > .sidebar :is(button,a):focus-visible {
      outline: 2px solid var(--lc-menu-accent);
      outline-offset: -2px;
    }
    body > .sidebar :is(.sidebar-quick-add,.quick-add-task,#sidebar-task-add) {
      border-radius: 12px;
      min-height: 44px;
    }
    """
}
