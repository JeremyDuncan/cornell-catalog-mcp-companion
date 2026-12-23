# Cornell Catalog MCP Companion

The code for **Ask the Cornell Catalog**, a native Mac app for asking the Cornell University Library catalog questions, answered by **your own
Claude Code or Codex** through the catalog's MCP tools.

<img src="docs/screenshots/chat.png" width="760" alt="An answer listing which Toni Morrison novels are on the shelf, in tables with links to records">

```mermaid
flowchart LR
    app["Ask the Cornell Catalog<br/>(Mac app)"]
    agent["Your Claude Code or Codex"]
    server["The catalog's MCP server<br/>(read-only)"]
    app -->|"Chat questions"| agent
    agent -->|"Searches and records"| server
    app -->|"Library tools, such as Browse the Shelf"| server
```

## Install

Open the `.dmg`, drag **Ask the Cornell Catalog** to Applications, and open it. Needs macOS 14 or newer,
on Apple silicon or Intel.

**The first time you open it, macOS blocks it**, because the app isn't signed by Apple. To allow it:

1. Try to open the app, then close the warning.
2. Go to System Settings → **Privacy & Security** and scroll down to *Security*.
3. Click **Open Anyway** beside the app's name, and confirm.

You do this once for each version you download.

To build the app from its code instead, see [Build from source](#build-from-source-developers).

**Then enter the address of the catalog's MCP server.** The app doesn't come with one, so get it from whoever gave
you the app. The app opens once the server answers, and remembers the address on that Mac only.

<img src="docs/screenshots/welcome.png" width="760" alt="The first screen, asking for the MCP server's address">

The app looks for Claude Code and Codex and uses whichever is ready. If neither is, it says so (in the
window and with a macOS notification) and offers **Install** and **Sign In** buttons, which run the
company's own installer and sign-in. You need only one of them.

<img src="docs/screenshots/setup.png" width="760" alt="The setup screen, with Install and Sign In buttons for Claude Code">

## What it does

- Streams answers with links to records, and takes follow-up questions
- Agent and model picker, ready-made prompts, "Show tool usage"
- Past conversations in the sidebar, with search. They're saved on this Mac only.
- Saves a conversation as PDF, Word, web page or Markdown; tables as Excel or CSV; and files the agent writes
- View it beside a browser: Window → Keep on Top of Other Windows (⌥⌘T)

<img src="docs/screenshots/prompts.png" width="760" alt="The list of ready-made prompts, by use">

### For finding and using books

- **Saved Records**: under an answer, choose *Save or Cite*, then **Save** beside each record you want to keep. The list lasts across
  chats. Check what's available now, or export to Excel, Zotero/EndNote (RIS) or BibTeX.

  <img src="docs/screenshots/saved-records.png" width="760" alt="Saved Records, with what is on the shelf now">

- **Cite**: any record as APA, MLA or Chicago. The app formats these from the catalog record; the AI has no part in it.

  <img src="docs/screenshots/cite.png" width="900" alt="One record cited in APA, MLA and Chicago style">

- **Browse the Shelf**: what sits beside a book, in call number order, as covers, spines or a list. Choose what to look in
  (author, title, subject, call number, or any of them), or click *Shelf* beside a record. *Browse Left* and *Browse Right* (or scrolling) go on in
  either direction, and more books are fetched before you reach them. The libraries above the shelf each show only that
  library’s own shelf, and *Group by library* gives each a shelf. *Ask AI About This Shelf* starts a chat about the books in view.
  *Ask AI About This Item* on the chosen book, and *Ask AI* beside each saved record, start one about that item alone.
  Covers come from Google Books: in the *Covers* view, the app sends it the OCLC numbers and ISBNs of the books around
  those in view, and nothing else. *Spines* and *List* don’t ask for any.

  <img src="docs/screenshots/shelf-covers.png" width="760" alt="Browse the Shelf, showing book covers in call number order">

  Grouped by library, as spines:

  <img src="docs/screenshots/shelf-by-library.png" width="760" alt="Browse the Shelf, with a shelf of spines for each library">

  Asking AI about one item:

  <img src="docs/screenshots/ask-about-item.png" width="760" alt="Ready-made questions about one saved record, and a box for your own">

- **Shelf Slip**: a printout of call numbers, by library and in shelf order, checked for availability as you print.
- **Quick question**: ⌃⌥⌘L opens a small question box over any app (change or turn off the shortcut in Settings).
  Or select a title anywhere and choose Services → **Find at Cornell**. While the shortcut is on, the app keeps
  running after you close its window; quit it with ⌘Q.

  <img src="docs/screenshots/quick-question.png" width="420" alt="The quick question box">

- **Ask a Librarian**: goes to the library's [form](https://cornell.libwizard.com/f/ask-a-librarian) in your browser, after
  telling you so. The app sends nothing.
- **Search History**: the searches the AI made for you, by chat. Each opens in the catalog: its results, or the advanced
  search form filled in. Buttons at the top go to the catalog's own search and advanced search.

  <img src="docs/screenshots/search-history.png" width="760" alt="Search History, with links to each search’s results and its search form">

### For library work

- **Check a List**: drop in a syllabus, bibliography or spreadsheet to see what Cornell holds, what's available and
  what's missing. Doubtful matches are marked *Please check* for a person to decide. Exports to Excel or CSV.

  <img src="docs/screenshots/check-a-list.png" width="760" alt="A checked reading list: four titles held, one not found">

- **Collection Snapshot**: how many records a topic has by decade, format, language and library, as charts, Excel or
  a picture.

  <img src="docs/screenshots/collection-snapshot.png" width="760" alt="Charts of the records about bee culture by year and format">

- **Custom Prompts**: sets of your own questions, to share with colleagues as a file.

These call the catalog's MCP tools directly and don't need an AI agent, with one exception: to find the titles in
ordinary text (PDF, Word, pasted text), Check a List sends that text to your agent. Titles it returns that aren't in
the document are dropped. Spreadsheets with a Title or ISBN column, RIS and BibTeX aren't sent to it.

The app calls the catalog one request at a time and retries when it's told the search took too long, so a long list
or a broad topic can take a few minutes.

## Changing the MCP server

Settings (⌘,) → **MCP server**. Enter an address, with or without `/mcp`, and Save; the app checks that it
answers. It must be `https://`, except for a server on your own computer (`http://localhost:3000`).

Tool results link to the production catalog. "Open records on this server's site" sends those links to the
MCP server's own site instead. Turn it off if the MCP server isn't also a catalog website.

No server address is in the code, and none should be added: the user enters it when the app first opens.
The only library website named in the code is the public catalog, `catalog.library.cornell.edu`, to recognize links to records.

## What the agent can do

Only call the tools of the MCP server set in Settings.

- **Claude Code**: no built-in tools (no shell, no files), the catalog as its only MCP server, anything else
  refused, and your settings, hooks and CLAUDE.md files not loaded.
- **Codex**: runs inside a macOS sandbox that hides your home folder except `~/.codex`, with its own
  read-only sandbox on, web search, apps and plugins off, and your `config.toml` not loaded.


## Build from source (developers)

**You need the complete Xcode, version 16 or newer**, on macOS 14 or newer. Apple's smaller Command Line Tools aren't
enough. There are no other dependencies. This is only for building the app from its code: people who install it from
the `.dmg` don't need Xcode at all.

### 1. Set up Xcode (once per Mac)

Skip this if you already use Xcode on this Mac.

1. Install [**Xcode from the Mac App Store**](https://apps.apple.com/app/xcode/id497799835). It's free, but it's a big download, so it can take a while.
2. Open **Xcode** from your Applications folder.
3. Click **Agree** on the license, and enter your Mac password if it asks.
4. If it offers extra platforms such as iOS, leave only **macOS** selected. The others are large and this app doesn't use them.
5. When the "Welcome to Xcode" window appears, it's finished. You can quit Xcode and won't need to open it again for this.

### 2. Build and open the app

Get a copy of this project, go to its folder in Terminal, and run:

```sh
cd path/to/cornell-catalog-mcp-companion
./run.sh
```

The script checks that your Mac has what's needed, builds the app and opens it. After changing the code, run it again.

An app you build yourself opens without the Privacy & Security step. When it asks, enter the address of the
catalog's MCP server. To chat, you also need Claude Code or Codex; the app helps you install one and sign in.

### Other tasks

To make the `.dmg` for other people, which goes in `dist/`:

```sh
scripts/build-app.sh
VERSION=1.2.0 scripts/build-app.sh              # the same, with a different version number
```

To work on the code in Xcode, open `Package.swift`. Run the app with the script, though: notifications and
the agents' icons need the finished `.app`.

```sh
swift test --skip Live                          # unit tests
export CATALOG_LIVE=<MCP server address>        # for the live tests below
swift test --filter LiveCatalogTests            # the real catalog, and one small question to Claude Code
swift test --filter LiveTests                   # real questions through your installed agents (uses your accounts)
```

After changing `scripts/make-icon.swift`, run `swift scripts/make-icon.swift` to redraw the icon.

## Code

| Path | What it is |
|---|---|
| `Sources/CatalogCore/Agent.swift` | Finding, installing, signing in to and running the agents |
| `Sources/CatalogCore/ClaudeAgent.swift`, `CodexAgent.swift` | How each agent is locked down, and reading its output |
| `Sources/CatalogCore/CatalogEndpoint.swift` | The MCP address, the connection check, where record links go |
| `Sources/CatalogCore/SystemPrompt.swift`, `Prompts.swift` | The agent's instructions; the prompt library |
| `Sources/CatalogCore/Markdown.swift`, `Export.swift`, `Spreadsheet.swift` | Answers as formatted text; saved files |
| `Sources/CatalogCore/Record.swift`, `SavedList.swift`, `Citation.swift` | Catalog records and availability; the saved list and shelf order; citations, RIS and BibTeX |
| `Sources/CatalogCore/ListCheck.swift`, `Snapshot.swift` | Reading and matching lists; collection snapshots |
| `Sources/CatalogCore/Shelf.swift`, `LibraryStack.swift` | Browsing the shelves in either direction; one library's own shelf |
| `Sources/CatalogCore/Covers.swift` | Finding cover pictures |
| `Sources/CatalogCore/ShelfLayout.swift`, `Sources/CatalogApp/ShelfStrip.swift` | The scrolling shelf, which keeps books in place as others are added |
| `Sources/CatalogCore/SearchHistory.swift` | The catalog's own pages for searches the agent made |
| `Sources/CatalogApp/` | The app: `AppModel.swift` holds the state, the rest is views |
| `docs/screenshots/` | The pictures in this README |
