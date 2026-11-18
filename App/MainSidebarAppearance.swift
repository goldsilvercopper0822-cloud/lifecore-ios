import Foundation

enum MainSidebarAppearance {
    static func script(host: String) -> String? {
        guard let cssData = try? JSONEncoder().encode(css),
              let hostData = try? JSONEncoder().encode(host) else { return nil }
        return """
        (() => {
            const { hostname, pathname } = window.location;
            if (hostname !== \(String(decoding: hostData, as: UTF8.self)) || pathname !== "/static/lifecore-main30.html") return;
            const sheet = new CSSStyleSheet();
            sheet.replaceSync(\(String(decoding: cssData, as: UTF8.self)));
            document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
        })();
        """
    }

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
    body > .sidebar .tv-add {
      border-radius: 12px;
      min-height: 44px;
    }
    [data-view="tasks"] {
      background: var(--lc-task-canvas);
    }

    :is([data-view="tasks"], #tasks) {
      --lc-task-canvas: #f2f2f7;
      --lc-task-surface: #fff;
      --lc-task-text: #1c1c1e;
      --lc-task-secondary: #595960;
      --lc-task-line: #d9d9e0;
      --lc-task-blue: #0059bc;
      --lc-task-selected: #dcecff;
      color: var(--lc-task-text);
      font-family: -apple-system, BlinkMacSystemFont, sans-serif;
    }
    @media (prefers-color-scheme: dark) {
      :is([data-view="tasks"], #tasks) {
        --lc-task-canvas: #1c1c1e;
        --lc-task-surface: #2c2c2e;
        --lc-task-text: #f2f2f7;
        --lc-task-secondary: #c3c3ca;
        --lc-task-line: #48484a;
        --lc-task-blue: #89c2ff;
        --lc-task-selected: #183653;
      }
    }
    :is([data-view="tasks"], #tasks) :is(.tv-heading,.tv-heading h2,.tv-task-title) {
      color: var(--lc-task-text) !important;
    }
    :is([data-view="tasks"], #tasks) :is(.tv-count-line,.tv-note,.tv-sort-label) {
      color: var(--lc-task-secondary);
    }
    :is([data-view="tasks"], #tasks) :is(.tv-table,.tv-card,.tv-search input,.tv-filters input:not([type="checkbox"]),.tv-filters select,#tv-fields) {
      background: var(--lc-task-surface);
      color: var(--lc-task-text);
      border-color: var(--lc-task-line);
      border-radius: 10px;
      box-shadow: none;
    }
    :is([data-view="tasks"], #tasks) .tv-table th {
      background: var(--lc-task-canvas);
      color: var(--lc-task-secondary);
    }
    :is([data-view="tasks"], #tasks) .tv-table :is(th,td) {
      border-color: var(--lc-task-line);
    }
    :is([data-view="tasks"], #tasks) .tv-table td:not(:first-child) {
      color: var(--lc-task-secondary);
    }
    :is([data-view="tasks"], #tasks) .tv-table tbody tr:hover {
      background: var(--lc-task-selected);
    }
    :is([data-view="tasks"], #tasks) #tv-tabs button {
      font-weight: 500;
      border-radius: 8px;
    }
    :is([data-view="tasks"], #tasks) #tv-tabs button[aria-selected="true"] {
      color: var(--lc-task-blue);
      background: var(--lc-task-selected);
      font-weight: 600;
    }
    :is([data-view="tasks"], #tasks) :is(.tv-toolbar,.tv-filters,.tv-extra-filters) button {
      border-radius: 10px;
    }
    :is([data-view="tasks"], #tasks) :is(button,a,input,select):focus-visible {
      outline: 2px solid var(--lc-task-blue);
      outline-offset: -2px;
    }
    """
}
