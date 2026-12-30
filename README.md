# Mordor

**An AI chat and agent workspace for Palantir Foundry that runs on your own Windows PC.**

Mordor gives you a desktop chat window wired to your Foundry enrollment. You talk to the models on Foundry's LLM gateway, and in Agent Mode the model can look things up and do work for you: ontology objects, Foundry SQL, the `/api/v2` REST API, files in a local folder you pick, and the web. Nothing needs installing beyond what Windows already ships with, and no admin rights are needed.

Under the hood it is a small PowerShell web server (the "relay") that listens only on `127.0.0.1`, plus a plain HTML/JS front end opened in a Microsoft Edge app window. Your Foundry tokens are encrypted at rest with Windows DPAPI.

> Current version: **1.3.0** (set in `scripts/mordor-common.ps1`). `INSTALL GUIDE.txt` still says 1.2.0.

---

## Contents

- [Requirements](#requirements)
- [Install](#install)
- [First run: connect to Foundry](#first-run-connect-to-foundry)
- [Using Mordor](#using-mordor)
- [Agent tools](#agent-tools)
- [Where your data lives](#where-your-data-lives)
- [Security model](#security-model)
- [Uninstall](#uninstall)
- [Project layout](#project-layout)
- [Relay API](#relay-api)
- [Troubleshooting](#troubleshooting)
- [Known limits](#known-limits)
- [License](#license)

## Requirements

- Windows 10 or 11 with the built-in **Windows PowerShell 5.1** (PowerShell 7 is not used).
- **Microsoft Edge** for the standalone app window. If Edge isn't found, Mordor opens in your default browser instead.
- A **Palantir Foundry** enrollment URL and a **Bearer token** (personal access token) for it.
- Access to Foundry's **LLM gateway / Language Model Service** if you want to chat with models.

## Install

1. Download the repository (or a `.zip` of it) and **extract the whole folder**. Running a `.bat` from inside an unextracted `.zip` won't work, and the installer tells you so.
2. Double-click **`Install Mordor.bat`**.

The installer:

- stops any Mordor relay that is already running,
- copies `app/`, `scripts/` and the root files to `%LOCALAPPDATA%\Mordor`,
- removes the "downloaded from the internet" mark from those files,
- creates **Mordor** shortcuts on the Desktop and in the Start Menu (plus **Uninstall Mordor** in the Start Menu),
- starts the relay, checks that it answers on `http://127.0.0.1:7788`, and opens the app.

Running the installer again is how you **update**. It keeps everything in `%LOCALAPPDATA%\Mordor\data` (tokens, settings, chats, usage).

Optional switches when running `scripts\install.ps1` directly: `-NoLaunch` (don't open the app afterwards) and `-NoDesktopShortcut`.

**Run without installing:** double-click **`Start Mordor.bat`** in the extracted folder. It starts the relay and opens the window from where it is. Your data still goes to `%LOCALAPPDATA%\Mordor\data`.

## First run: connect to Foundry

1. Click the **connection card** at the bottom of the left sidebar (or the **Settings** gear).
2. Click **+ Add Instance** and fill in:
   - **Connection Label**: any name you like.
   - **Foundry Base URL (HTTPS)**: for example `https://yourcompany.palantirfoundry.com`. If you paste a URL ending in `/api`, `/workspace` or `/multipass`, Mordor trims it back to the host. HTTPS is required (plain HTTP is only allowed for `localhost`).
   - **Bearer API Token (PAT)**.
   - Optional: **Default Ontology API Name**, **Default LLM Model**, and **Network Proxy Mode** (System Default, Direct, or a Custom HTTP proxy).
3. Click **Test Connection**, then **Save & Connect**.

You can save several Foundry instances and switch between them. Use **Sync** to discover which gateway models and ontologies your token can reach.

## Using Mordor

The window has a conversation list on the left and the chat on the right. Everything else is in the composer toolbar under the message box.

| Control | What it does |
| --- | --- |
| **Mode: Chat / Plan / Agent** | **Chat** is plain Q&A. **Plan** lets the model use read-only tools to research and write a plan. **Agent** adds tools that can change things (see below). |
| **Model** | Pick a Foundry LLM gateway model, or enter a custom model ID or RID. |
| **Effort** | Quick, Standard or Thorough. Maps to the model's reasoning setting where the model supports one. |
| **Context gauge (`~Nk`)** | Shows roughly how much of the model's context window the conversation uses. Click it to compact older turns into a summary. |
| **Commands (`/`)** | Quick commands: `/whoami`, `/ontologies`, `/spaces`, `/objects`, `/actions`, `/sql`, `/api`, `/compact`, `/help`. |
| **Attach** | Adds a document's text to the conversation. Supports `.docx`, `.xlsx`, `.pptx`, `.pdf`, `.csv`, `.json`, `.md`, `.txt` and source files, up to 20 MB. |
| **Folder** | Opens a Windows folder picker. The agent's file tools only work inside this folder. |
| **Web search** | Turns the web search and web page tools on or off. |

**Settings** also covers theme (System, Light, Dark), an accent color, the active ontology, token usage, and **Confirm writes**, which is on by default.

### Models

Mordor knows the request formats for the OpenAI, Anthropic and Gemini models that Foundry's gateway proxies, and for Language Model Service functions. **Sync** probes the gateway with your token and lists only the models that actually answer, so what you see depends on your enrollment.

## Agent tools

These are the tools the model can call. Plan Mode gets only the read-only ones, and Mordor blocks the others in Plan Mode even if a model asks for them.

**Read-only (Plan and Agent):**

- `workspace_list`, `workspace_read`, `workspace_search`: browse and read files in the chosen folder
- `foundry_whoami`, `foundry_ontologies`, `foundry_object_types`, `foundry_search_objects`, `foundry_aggregate`, `foundry_spaces`, `foundry_action_types`, `foundry_dataset_schema`, `foundry_sql`, `foundry_rest_get`
- `web_search`, `web_fetch`: search uses DuckDuckGo's HTML pages

**Agent only:**

- `workspace_write`: create or overwrite a file in the chosen folder. Asks you first when **Confirm writes** is on.
- `foundry_rest`: call any Foundry `/api/v2/...` endpoint with GET, POST, PUT, PATCH or DELETE. Changing calls ask you first when **Confirm writes** is on.
- `run_powershell`: run a PowerShell 5.1 command in the chosen folder (or your user profile folder if none is set). **Always** asks you first, stops after 30 seconds, and runs with your full Windows permissions.

Read every approval dialog before you click **Approve & Execute**. Once a PowerShell command runs, it is not limited to the workspace folder.

## Where your data lives

Everything is stored per Windows user under `%LOCALAPPDATA%\Mordor\data`:

| File | Contents |
| --- | --- |
| `profiles.json` | Saved Foundry instances. Tokens are sealed with DPAPI (`dpapi:v1:` prefix) and show only as a hint like `abcd****wxyz` in the app. |
| `settings.json` | App settings, including the relay port. |
| `chats.json` | Your saved conversations, in plain text. |
| `usage.json` | Token usage ledger per profile and model. |
| `window-profile\` | The Edge app window's browser profile. |

The relay port defaults to **7788**. Change it with the `MORDOR_PORT` environment variable or a `port` value in `settings.json` (1024 to 65535).

## Security model

- The relay listens only on **`127.0.0.1`**, and the launcher checks that the relay on that port belongs to your Windows user.
- Every `/api/*` call except the health check must carry an `X-Mordor-Client: 1` header, and any `Origin` header must be `http://127.0.0.1:<port>` or `http://localhost:<port>`. This stops ordinary websites in your browser from driving the relay.
- Tokens are encrypted with **Windows DPAPI (CurrentUser scope)**, so only your Windows account on this PC can decrypt them. The relay sends the front end only a masked hint, never the token.
- Foundry URLs must use HTTPS, and link-local (`169.254.*`) and `0.0.0.0` targets are refused.
- Workspace file tools refuse any path that resolves outside the folder you chose.

Other programs running as your Windows user can still reach the relay and read your data folder, the same as with any local app.

## Uninstall

Double-click **`Uninstall Mordor.bat`** (or the Start Menu shortcut). It stops the relay, removes the shortcuts and program files, and asks:

- **1** (default): keep `%LOCALAPPDATA%\Mordor\data`, so saved instances and chats are there if you reinstall.
- **2**: delete everything, including saved tokens and chat history.
- **Q**: cancel.

## Project layout

```
Install Mordor.bat      Installer / updater (runs scripts\install.ps1)
Start Mordor.bat        Run in place without installing
Uninstall Mordor.bat    Uninstaller (copies itself to %TEMP% first)
INSTALL GUIDE.txt       Plain-text install notes
app/
  index.html            Single-page UI
  app.js                UI logic, settings, Foundry calls, slash commands
  mordor-agent.js       Chat / Plan / Agent loop and tool definitions
  styles.css            Styles and themes
  logo.svg, manifest.webmanifest
scripts/
  install.ps1           Copies files, makes shortcuts and icon, starts relay
  launch-mordor.ps1     Starts the relay if needed and opens the Edge window
  uninstall.ps1         Removes program files, optionally data
  mordor-common.ps1     Version, paths, DPAPI helpers, port, relay checks, icon
  mordor-relay.ps1      The 127.0.0.1 HTTP relay and its /api routes
  mordor-llm.ps1        Model catalog, discovery and LLM gateway chat
  mordor-features.ps1   Usage ledger, document text extraction, workspace ops, web search
  pick-folder.ps1       Windows folder picker
```

## Relay API

The front end talks to the relay over these local routes. All except `/api/health` need the `X-Mordor-Client: 1` header.

| Route | Purpose |
| --- | --- |
| `GET /api/health` | Identity check used by the launcher |
| `GET /api/state` | Profiles, settings, models, ontologies, usage |
| `POST /api/profiles/save`, `/activate`, `/delete` | Manage Foundry instances |
| `POST /api/settings` | Save settings |
| `GET/POST /api/llm/models`, `/api/ontologies/sync` | Discover models and ontologies |
| `POST /api/llm/chat`, `/api/llm/compact` | Chat and compaction via the LLM gateway |
| `GET /api/llm/usage` | Token usage |
| `POST /api/docs/parse` | Extract text from an attached document |
| `POST /api/workspace/pick-folder`, `/set`, `/op`, `/exec` | Workspace folder, file ops, PowerShell |
| `POST /api/web/search`, `/api/web/fetch` | Web tools |
| `GET /api/chats`, `POST /api/chats/save` | Conversation history |
| `POST /api/palantir/test`, `/api/palantir/proxy` | Test a connection and forward Foundry API calls |
| `POST /api/shutdown` | Stop the relay |

## Troubleshooting

- **"This folder has not been extracted yet."** Right-click the `.zip`, choose **Extract All…**, and run the `.bat` from the extracted folder.
- **"Mordor local relay failed to respond … within 10 seconds."** Another program may be using port 7788. Set `MORDOR_PORT` to a free port and start Mordor again.
- **Connection or model calls fail on VPN.** Try **Network Proxy Mode → Direct Connection (No Proxy)** for that instance, or set a custom proxy.
- **No models after Sync.** Your token may not have access to the LLM gateway, or your enrollment may not offer those models. You can still type a model ID or RID by hand.
- **Taskbar or shortcut icon looks old after an update.** The installer clears Edge's icon cache and uses a new icon file name, but Windows can take a sign-out to catch up.

## Known limits

- **Windows only.** It relies on Windows PowerShell 5.1, DPAPI, WScript shortcuts and Edge.
- **PDF text extraction is basic.** It reads simple text from PDF content streams. Scanned PDFs and some fonts or encodings come out empty or garbled.
- **The model list is a built-in catalog** that Sync checks against your gateway. New models need either a catalog update or the custom model field.
- **Chats and usage are stored unencrypted.** Only tokens are DPAPI-sealed.
- **Version labels differ.** The code reports 1.3.0, while `INSTALL GUIDE.txt` still says 1.2.0.

## License

Mordor is licensed under the [Apache License 2.0](LICENSE). You may use, change and share it, including commercially, as long as you keep the license and copyright notices and mark files you changed. It comes with no warranty.
