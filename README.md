# Mordor - Palantir Foundry AI Workspace

**Mordor** (`v1.2.0`) is a zero-dependency Windows desktop and local-relay workspace for **Palantir Foundry**, featuring a standalone batch installer, `127.0.0.1` loopback relay, and Windows CurrentUser DPAPI token vault.

## Key Capabilities

- **Headerless Single-Workspace Shell**:
  - Clean left conversation rail with your saved sessions, instant theme toggle, settings dialog, and active Foundry connection status footer.
  - Full-height conversational canvas with zero top headers or multi-tab clutter.
- **Unified Bottom Composer Toolbar**:
  - **Mode Selector (`Chat` / `Plan` / `Agent`)**: Switch directly in the composer toolbar between conversational Q&A, structured planning, and multi-step autonomous Agent Mode across Palantir `/api/v2` routes, Ontology objects, Foundry SQL, local workspace files, and Web Search.
  - **Model Selector & Reasoning Effort**: Pick Foundry LLM Gateway models (plus enrollment model sync and custom model/RID entry) and adjust Effort (`Quick`, `Standard`, `Thorough`).
  - **Context Gauge & One-Click Compact (`~Nk`)**: Live context-window gauge chip inside the toolbar that shifts from neutral to warm/hot as context fills and compacts older turns into a summary when clicked.
  - **Condensed `/` Commands Menu**: One-click command menu for `/whoami`, `/ontologies`, `/spaces`, `/objects`, `/actions`, `/sql`, `/api`, `/compact`, and `/help`.
  - **Attach Docs, Workspace Folder & Web Search**: Native extraction for `.docx`, `.xlsx`, `.pptx`, `.pdf`, `.csv`, `.json`, `.md`, `.txt`, and source code; sandboxed local workspace folder selection; and live Web Search toggle.
- **DPAPI Multi-Instance Vault**:
  - Connect any Palantir Foundry base URL and seal Bearer tokens at rest under `%LOCALAPPDATA%\Mordor\data\profiles.json` with Windows CurrentUser DPAPI.

## Quick Start (No Admin Required)

1. Double-click **`Install Mordor.bat`** to install into `%LOCALAPPDATA%\Mordor` and create Desktop & Start Menu shortcuts.
2. Or double-click **`Start Mordor.bat`** to launch directly.
3. Click the **Connection card** in the bottom-left sidebar (or the **Settings** gear), enter your Palantir Foundry base URL and Bearer token, and click **Save & Connect**.
