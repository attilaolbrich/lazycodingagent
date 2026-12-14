# Workspace layout and panels

The main window is an IDE-style layout: navigation on the left, a tabbed center area, optional side panels, and an optional bottom terminal.

## Title bar

The main window uses a **custom title bar** (no native OS caption or window buttons) so the chrome looks the same on Windows, Linux, and macOS:

- **Owl logo** on the left (embedded in the app).
- **Application menu** (File, View, Workspace, …) in the same strip.
- **Minimize, maximize, and close** on the right, drawn by the LCA theme.
- **Drag** the title bar (logo area, menu background, or empty space to the right of the menus) to move the window after a short pointer movement (so **double-click** can toggle maximize without starting a drag). **Double-click** that area to maximize or restore.
- **Resize** by dragging the outer edge of the main window (within a few pixels of the border). On **Windows**, the OS handles this natively. On **macOS (Cocoa)**, the window uses AppKit’s resizable unified chrome (transparent title bar, custom LCA strip) so edge resize behaves like a normal desktop window; title-bar drags use AppKit window drag. On **Linux (GTK2)**, the app tracks the pointer to move or resize the frameless window; **GTK3** builds can use the toolkit’s native move/resize when available.

### Manual check (Linux / macOS)

After building on **Qt5**, GTK, or Cocoa, verify: on **cold start** the main window is centered and min/max/double-click work before you drag the title bar; drag the title bar to move; double-click the title strip to maximize/restore; use min/max/close; open a menu flyout and a keyboard shortcut; toggle light/dark theme; drag a window edge to resize. On **Qt5** the main window stays **frameless** (no native title bar). Lazarus Qt5 would otherwise leave the window at a fixed size after each resize (`bsNone`), which blocks the window manager from honoring maximize— the app clears that lock so **maximize and restore use the same native Qt path as desktop shortcuts** (e.g. Super+Up on GNOME). Linux Qt5 builds always use **`QT_QPA_PLATFORM=xcb`** (set before Qt starts). Initial placement is applied to the Qt widget after the splash. On mixed-scale **dual monitors**, maximize on each screen before and after restore, and compare the custom max button with Super+Up. After moving the window, repeat maximize and restore several times. For Qt5 X11/XWayland troubleshooters, run with **`LAZY_DEBUG_CHROME=1`** and read **stderr** (e.g. `LAZY_DEBUG_CHROME=1 ./lazycodingagent 2>&1`) for window state and geometry. On **macOS**, also confirm the window is not stuck at a fixed size after install from a release build.
- **Detached panels** still use the normal system title bar on their floating windows.

## Navigation rail

The narrow left **activity bar** switches views:

- **Workspace** — registered workspaces list. Select one to switch the active project. **+ New Workspace** opens the new-workspace flow. **Remove from List** (or **Delete** with a row selected) drops the workspace from LazyCodingAgent only; you can remove all entries until the list is empty. The folder on disk and saved chat sessions in app config are kept.
- **Projects** — file tree for the workspace. **Right-click** a file or folder for **Open in Lazy Coding Agent** (files only; same as double-click), **Open in File Manager** (reveal in the OS file browser), or **Open with Default Application** (OS default handler). On Linux, revealing a file in the file manager uses the desktop’s FileManager1 service when available; otherwise the parent folder may open without a guaranteed selection.
- **Sessions** — chat session list (active and archived). **Right-click** a session for **Archive Session**, **Restore Session**, or **Permanently Delete...** (chat data only; project files are not touched). **Delete** with a row selected also permanently deletes that session.
- **Bots** — agent presets and prompt setups.
- **Tools & Logs** — per-step execution log for the active session: user prompts, model steps (`Step N/M · Model:`), and each tool’s input/output (`Step N/M · tool_name(...)`). Click a row to open **Execution Detail**; during an active run new rows follow into that panel until you select an older row.
- **Tasks & Plans** — session task list from the todo tool.
- **Tool Errors** — failed tool calls for the active session (click a row for full arguments and output). The subtitle shows the on-disk log path; hover for the full path.

Icons are tooltipped; the active rail button stays **down** (speed-button group).

## Roadmap setup dialogs (Workspace menu)

**Multi-Agent Workspace…** opens a read-only summary of the built-in **Planner**, **Coder**, and **Reviewer** roles for the active workspace. The app enforces the sequential flow (**Planner** → human **Approve** → **Coder** → **Reviewer**) from **Execution Plans** with **Run next**; repairs after the first implementation are limited (3); the reviewer cannot write files. Custom roles are not editable yet. Add/edit workflow controls stay disabled.

**The Brain…** opens as a **modal setup dialog** with a **COMING SOON** banner for fuller learning features. The **Enable The Brain for this workspace** checkbox is **off** until you turn it on (stored in app settings per workspace). After an Agent run, an explicit **remember that …** phrase in your message can become a **workspace candidate** memory; text that looks like a secret (API keys, bearer tokens, and similar) is dropped and not stored. Use **Approve** or **Reject** on candidates in the dialog; edit the text before Approve if needed. When learning is enabled, **approved** memories are sent on the **user message** as an untrusted preference block (not system instructions), before knowledge excerpts; while disabled, nothing is sent. **Delete** and **supersede** take effect on the next run. SQLite storage for user-level and workspace-level memories already exists.

**Workspace → Execution Plans…** is the live **project tracker** for the active workspace: choose a plan, see tasks in order with status and blocker, **Refresh**, **+ New plan** (empty plan allowed), **Approve** for human approval on a task, **Run next** to advance one workflow stage per click (planner, coder, or reviewer — repair limit three after the first implementation; the reviewer is read-only for file writes), and **Open evidence** to show a linked saved trace in **Execution Detail** (no model call). When a workflow stage stored the trace, **Open evidence** shows **role** and **stage** at the top of Execution Detail. Status is stored in the workspace database; the app also writes `.plan/execution/<planId>/progress.md` under the workspace folder. After a restart, when you open a workspace, any task that was still **running** is shown as **blocked** with an interrupted-by-restart note and is not executed again until you act on it.

| Menu item | Purpose |
| --- | --- |
| **Multi-Agent Workspace…** | Read-only list of seed roles and a short description of the sequential execution-plan workflow; custom roles are not editable yet. |
| **Execution Plans…** | Project-level execution plans and tasks from the workspace database; markdown copy under `.plan/execution/<planId>/progress.md`. Not the same as **Tasks & Plans** on the nav rail (session todos from the agent todo tool). |
| **Workspace Knowledge Base…** | Add a Markdown or text file from the workspace, pasted text, a website URL, a local PDF with a text layer, or a Confluence page (base URL, root page id, Bearer API token), list sources, remove one after confirm, disable a source to drop its indexed text while keeping the row, reindex the selected source, and cancel the running job. **Enable remote knowledge** (off by default) adds an optional POST URL and API token for a hosted search endpoint; link-local and loopback base URLs are refused. URL depth defaults to this page only and is capped at 2 (at most 20 pages, 1 MB per page). Confluence walks child pages up to 50 pages total. Private, loopback, and link-local base URLs are refused for URLs and Confluence. PDFs are text-layer only (no OCR), capped at 10 MiB. The Confluence token is stored obfuscated in app settings (`lca-sec:v2:`), same as other API keys—not end-to-end encrypted. Remove deletes the source and its stored token. Ingest and embedding run off the UI thread. |
| **The Brain…** | Optional learning per workspace (off until enabled). Candidates from **remember that** in chat; Approve or Reject in the dialog. Approved memories attach to the user turn as a preference block when enabled. **Enable remote brain** (off by default) is separate from per-workspace learning: optional POST URL and token for list/add sync; private base URLs are refused. |

The **Workspace** menu also lists navigation shortcuts (Workspace, Projects, Agents, …) that switch the left panel; roadmap items above are separate configuration entry points.

### Tool error log file

Failures are also appended to `tool-errors.log` under the same user config folder as chat sessions (`lazycodingagent` beside session storage). The path is resolved at runtime on **Windows, Linux, and macOS** (see the Tool Errors panel subtitle). The file is JSONL (one JSON object per line). Clearing the panel only clears the in-memory list for the current session; delete the file manually if you want to reset the on-disk history.

## Center area

The center header tab strip switches three **PageControl** pages (no **+** on this strip):

- **Chat** — a **session tab strip** under the page header lists every non-archived chat (**+** for new session, **✕** to archive). Below that: conversation history rendered as **Markdown** (headings, bold, code, lists — subset, not full GFM), current session label, composer, mode and model combos, Stop and Run.
- **Editor** — one `SynEdit` buffer for the file you opened from Projects (prompted to save if dirty before replacing). Font size scales with display DPI. Use normal mouse selection and **Ctrl+C** / **Ctrl+A** (and other standard SynEdit shortcuts) to copy code.
- **Markdown** — formatted preview when you open a `.md` file and choose **Preview** (same HTML renderer as chat). Choose **Source** to edit in the Editor tab.

There are **no** per-file editor tabs. Switch sessions from the Chat session tabs or **Sessions** in the nav rail; open another file from **Projects**.

## Right and utility panels

- **Guidelines / instructions** — workspace context on the right when enabled.
- **Utility panel** — `PageControl` with **Execution Detail** and **Plan**. Toggle via **Window → Panels → Utility Panel**. **Execution Detail** shows the selected log step as Markdown (section headings, fenced JSON, and prose blocks) in the same canvas Markdown view used elsewhere. **Plan** lists each open plan file as a **closable tab** (filename); switch tabs to change which plan is shown. The header shows the active plan path, a model picker, and **Build** (implements that plan in a new Agent session); the body renders the active plan as markdown.

## Panel visibility and detach

Use **✕** on navigation, guidelines, utility, or terminal panel headers, or **Window → Panels**, to show or hide those areas. The **center (chat / editor / markdown)** area has **⧉ detach** on its header but no **✕** — hide the chat panel from **Window → Panels** only. Layout and visibility persist when you restart the app.

Use **⧉** on navigation, chat, guidelines, utility, and terminal headers to **detach** the panel into a floating window (position and size are saved). Close the float window or click **⧉** again to re-dock.

## Terminal

**View → Terminal** opens a bottom dock with a real shell in the **workspace root**. Resize with the splitter above the status bar. On Linux, the embedded terminal needs PTY support (see README).

## Theme

**View → Toggle Light / Dark Theme** switches the in-app palette. The **application menu** lives in the custom title bar (`TLcaThemedTitleBar` / `TLcaThemedMenuBar`) on all platforms—not the macOS screen menu bar.

**Painted LCA chrome** on the main window (all platforms): navigation rail buttons, panel chrome buttons, chat/plan combos and send/stop buttons, navigation file/log/error lists, tab strips, and chat/plan markdown preview. Those controls use `LcaTheme` tokens and custom paint so they look the same on Windows, Linux, and macOS.

**Native islands** (stock LCL / OS styling where noted):

- **Code editor** (`TSynEdit`) — syntax colors via theme hooks; scrollbars follow the OS.
- **Chat prompt** (`TMemo`) — native text field and scrollbars.
- **Projects tree** (`TTreeView`) — native tree widget.
- **Terminal** (`TLcaTerminalPanel`) — embedded shell view; terminal scrollbars follow the OS.
- **Settings and dialogs** — use the same painted buttons and combos as the main window (`TLcaPaintButton`, `TLcaPaintComboBox`).

**Scrollbars:** Chat history, plan body, and navigation lists use **LCA-painted** scrollbars. The editor, prompt, tree, and terminal use **OS widget** scrollbars. Menu dropdowns may follow the OS theme even when the title bar is themed.

## Tips

- Use splitters between panels to resize.
- Combo **Height** is set in the Lazarus form (chat footer, plan header, Settings). Theme styling does not override that size; if a combo looks wrong after a resize, try toggling theme once.
