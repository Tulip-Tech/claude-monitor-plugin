# What the usage monitor collects

Our teams share a few Claude accounts (Team seats or logins), each used through teammates' setup tokens. This
monitor shows admins how each account's allowance is used, so everyone keeps access and misuse can be spotted. It
also gives the company's performance system a monthly summary per person, and the number of days you use Claude Code
counts toward your quarterly review score (see "Monthly summaries for the performance system"). This page lists everything the plugin on your computer sends. The list is enforced in code: the server keeps only the fields named here (`apps/server/src/otlp.ts`)
and drops the rest on arrival.

**Only the company's Claude organization.** The plugin acts only while Claude Code uses the company's Claude
organization. It reads which account Claude Code signed in with (`oauthAccount` in `~/.claude.json`) on your computer
and never sends it. With another organization, such as a personal plan on the same computer, it does nothing: no
reports, no pairing prompt, no blocking. That holds for a personal plan signed in with your work email address too:
before your computer has paired, the plugin asks the monitor which organization is the company's, rather than going by
the email. A session on a setup token or an API key (from another organization, or Bedrock, Vertex and the like) counts
as the company's only if the company's managed settings reached it, which Claude Code does only for the company's own
credentials. The server also drops telemetry that names another organization.

**Two levels.** Usage metadata (the first table below) is collected by default. Content (your prompts, the
commands Claude runs, file contents, diffs and more) is collected only while a superadmin has switched it on.
Every switch starts off and applies from the device's next session.

## Device privacy

An active superadmin can link their dashboard account to their People record. For devices assigned to that person,
the monitor discards all prompt text, and discards session telemetry from outside the configured work repositories or
with no repository. It still records the account-wide allowance readings and device heartbeats, so an account's
readings can include usage from sessions the server discarded. Repository guard settings still apply, and in work
repositories the tool, trace and error content that is switched on can contain text that was also in a prompt.

The server operator can also list enrolled hostnames in `DEVICE_HOSTNAME_LIST` (comma-separated, case doesn't
matter). The server refuses enrollment and all telemetry from those devices, allowance readings and heartbeats
included, and from their next session on the current plugin the devices suspend the monitor's exporter and
status-line reporting.

Both rules cover telemetry that arrives after they're set. The server applies them on arrival, so they hold for older
plugins and for devices running on a cached policy too. Claude Code's own exporter can still send outside-work events,
which the server discards. Git provider sync, which the server runs on its own, and data already stored keep their own
settings and retention periods.

## Your work identity (Microsoft sign-in and pairing)

On a monitor with Microsoft sign-in, Claude Code works for the company's organization only on a device paired to the
work account of the person using it. Until it's paired, prompts and tool calls are blocked with a link to `/pair`.
They're also blocked while the monitor can't be reached, unless an admin switches on the outage override. Pairing stores:

- Your **work email and display name**, as Microsoft returns them when you sign in at `/pair`, on your People record.
  Your usage is counted under that person.
- For each device you pair: the email that confirmed it and when, plus the computer name, OS, plugin version and IP
  address the device sent when it asked. The pairing request itself (its codes stored only as hashes) is deleted two
  days after it expires.
- Which company Claude account the device uses, when the monitor can't tell: Claude Code on a setup token doesn't
  report it, so the pair page asks. You pick from account names (ones you hold or use first, then the others),
  or answer that you sign in with your own Claude login or aren't sure, and nothing is stored. Your pick only tells the
  monitor which account's allowance the device's usage counts against. If Claude Code later reports an account, that
  one is used instead.
- Admins who sign in to the dashboard with Microsoft: their email and IP in the audit log, for each sign-in and each
  failed attempt.

Superadmins can also record which person holds a company Claude account and from when, and merge two People records
or assign a device to a person by hand. Each such change is in the audit log.

Your work email is shown to the admins below, and appears in the dashboard's CSV exports of developer reports. It is
kept as long as your People record (until an admin removes or merges it).

## Who sees it

Only authorized admins. Superadmins see everything. A lead sees only the people a superadmin has assigned to them
(their usage, sessions, repositories, commits and alerts, and the allowance of the Claude accounts their devices use),
and can't change anything. Leads can't see captured content unless a superadmin turns that permission on, and then
only their own people's. Teammates don't have dashboard access, and the monitor shares nothing with anyone else, with
three exceptions:

- A superadmin can connect an internal Slack, Discord, or webhook channel for operational alerts, such as disabled
  hooks or outside-repo blocks.
- Superadmins can ask Claude about the data (see "Questions superadmins ask Claude" below).
- The company's performance system (PMS, in Odoo) reads a monthly summary of each person's usage by work email (see
  "Monthly summaries for the performance system" below).

How long it's kept:

- Captured content, when switched on: deleted after the content retention period (14 days by default).
- Questions superadmins ask Claude, with the answers: deleted after the same content retention period, since the
  answers quote captured content.
- Requests, tool and prompt events, prompt labels, Claude Code's counts and Git commits: deleted after the
  retention period set on the server (30 days by default).
- Daily totals per device: requests, sessions started, cost, active time, Claude Code's counts, models, which pipeline
  skills ran, and each repository's share of the cost. No time limit. They are worked out from the requests before
  those are deleted, so the monthly summaries keep working after the retention period.
- The audit log and admin alerts (a record of admin actions, device joins, prompt label categories, repository guard
  events, and every read by the performance system): one year.
- Allowance readings, your device's record (hostname, OS, join IP) and the token fingerprint: no time limit.
  Removing a device stops it reporting but keeps its record; deleting it is done by the admin in the database.
- Database backups, taken on the monitor's server before each update: the newest 10.

When the server operator enables `SADMIN_ALLOWED_DANGEROUS_ACTION`, superadmins can permanently delete session
telemetry from a person's profile. The monitor keeps a hashed identifier for each deleted session, so old or
ongoing exports can't bring those records back, and an audit entry naming the administrator, the person and the record counts.
Account-wide readings, Git records from the server's own sync, and the admin alerts and audit log already kept follow
their own retention rules.

## Monthly summaries for the performance system

The company's performance system (PMS, in Odoo) can read one month of Claude Code usage for each person who has a
work email here: the email you paired with. It matches you to your employee record by that email. For each month it
gets:

- Active days, sessions started and requests.
- Active hours: time you were active in Claude Code, and time Claude was working.
- The API-priced cost estimate, and what share of it was in work repositories, other repositories or no repository.
- Claude Code's own counts: commits, pull requests, lines added and removed, edits accepted and rejected.
- How much you used the company's CCR pipeline (`/ccr`, `/ccr-pm`, …): requests, sessions and days.
- The models used, with requests and cost for each.

It never gets prompts, Claude's responses, commands, file paths, diffs, captured content, repository names, session
ids, prompt labels, guard events, flags, or the names of any other skills.

A superadmin connects it with a read-only service token, created on the Admins page. The token can read these
summaries and nothing else. Every read is in the audit log under the token's name, and revoking the token cuts the
performance system off at once. Like the dashboard's flags, the figures show how much and where, not whether the work
was good.

How the PMS uses them (its own rules, set in Odoo, not by this monitor):

- **One figure is scored: the days you used Claude Code.** It's a "Claude Code use" line in the CCR & AI part of your
  quarterly score. The quarter's days are measured against a target, 10 days a month by default, and points stop
  growing once you reach it. With the default weights, it's worth up to 5 of that part's 15 points from Intern to SE L3
  (4 of 12 for a lead), and up to 3 of 10 at Senior levels (3 of 8 for a lead). Staff, Principal and manager levels
  have no such line. Days are scored rather than cost, requests or lines, so using Claude Code more heavily on a day
  earns nothing extra.
- **Some figures are context only.** Your review pack shows sessions, days you used the CCR pipeline, the share of work
  in work repositories, and the commits and pull requests made with Claude Code. None of them is scored. The PMS
  doesn't keep the cost, requests, lines changed or models.
- **Who sees them there:** your manager sees your review pack. HR and the PMS's super-admins see everyone's.

## Usage metadata

| What | Example | Why |
|---|---|---|
| Allowance readings from the status line | weekly 41%, resets Thu 06:00 | The account-wide meters everyone on that account draws on |
| A one-way SHA-256 hash of the Claude account id that Claude Code attaches to each request (`user.account_uuid`). The id itself, your email and the organization id are dropped on arrival | `5f0c9e…` | Keeping each account's allowance separate when several accounts are in use |
| Each Claude API request: model, effort, fast mode, token counts, API-priced cost estimate, duration, main conversation vs subagent | `claude-sonnet`, 12k input, 800 output | How much work each person runs |
| The skill a request ran under: its name only for the company's CCR pipeline (`ccr`, `ccr-pm`, …); any other skill is recorded as `other` | `ccr` | How much the CCR pipeline is used |
| Repository the session ran in (git remote, normalized) | `gitlab.com/office/api` | Work repositories vs outside work |
| How Claude Code was started | `cli`, `sdk-cli` | Interactive use vs scripted runs |
| Prompt events: **length only**, plus the slash command's name and source when the prompt is one | 68 characters, `/review` | Volume of asks, never their content |
| Tool calls: tool name, success, duration, input and output **sizes** | `Bash`, success, 1.2 s | What kind of work Claude did |
| Permission decisions: accepted or rejected, permission mode | `bypassPermissions` | Risky-mode usage |
| Compactions, subagent runs (type, tool count, duration), skill activations (skill name), permission-mode switches, API error status codes and retry attempt, session starts (new or resumed) | `auto` compaction | Context and reliability |
| Session, prompt and request ids, timestamps, your device's hostname and OS, the IP it joined from | `rafi-mbp`, Darwin | Grouping and time-of-day |
| SHA-256 fingerprint of the setup token in your Claude Code settings (none if the token only lives in your shell profile) | `d104be23077b…` | Spotting one token used by several people |
| Counts Claude Code keeps itself: commits and pull/merge requests Claude made, lines Claude added or removed, edits accepted or rejected (with file language), time you were active vs time Claude was working | 2 commits, +120/−30 lines | What the work produced |
| SHA-256 of the email git commits with in the session's folder (lowercased), sent once per new value. Never the email. The server compares it with author emails it already has from your org's commit sync and credits the matching ones to you; a hash that matches no commit tells it nothing | `5f1c09a2b7e4…` | Counting your commits without the admin typing your email |
| Plugin version and whether a token fingerprint was found, sent at each session start | `plugin-0.5.0` | Spotting outdated or misconfigured devices |
| A **label** for a prompt, decided on your computer (see below), with the session id | `credential-pasted` | Spotting misuse without reading prompts |
| Repository guard events, only when a superadmin turns on warn/block for outside-work or non-repo sessions: hook name, action (`warn` or `block`), reason (`outside_repo` or `no_repo`), normalized git remote, and tool name (for `PreToolUse`). Never file paths, shell commands, or prompt text | `UserPromptSubmit`, `block`, `outside_repo`, `github.com/personal/app` | Enforcing work-repository boundaries on the shared seat |
| Commits in the team's GitLab group and GitHub organization: author email, time, lines added/removed (fetched by the server from GitLab and GitHub, not from your computer) | `rafi@company.com`, +40/−12 | Comparing Claude's output with all output |

## Content the admin can switch on

Each switch is set in the dashboard's Settings. The server only keeps content whose switch is on when the
content arrives. Anything else is dropped, even if a device sends it. Your device applies the current
switches at the start of every session.

| Switch | What is sent | Example | Where it comes from |
|---|---|---|---|
| Prompt text | The full text of each prompt you send to Claude | "add pagination to the invoices endpoint" | Claude Code telemetry (`OTEL_LOG_USER_PROMPTS`) |
| Commands and tool input | Shell commands Claude runs (full command line), the parameters and input of every tool call, refused tool calls, tool error messages, and the git branch when Claude makes a commit | `git push origin main`, `{"file_path":"src/app.ts"}` | Claude Code telemetry (`OTEL_LOG_TOOL_DETAILS`) |
| File contents and diffs | Paths of files Claude reads, writes or edits; the contents of files Claude reads or writes; edit diffs; command output; what web fetches and searches return (each up to about 60 KB) | `src/app.ts`, a diff, test output | Claude Code beta tracing (`OTEL_LOG_TOOL_CONTENT`). Also turns on the device side of commands and tool input |
| API error messages | The error text when a Claude request fails | `Overloaded` | Claude Code telemetry |
| Commit messages and diffs | The message and diff of every commit in the team's GitLab group and GitHub organization, not only Claude's | "fix login redirect", the diff | Fetched by the server from GitLab and GitHub, not from your computer |

**Secrets.** Before storing any of it, the server replaces anything shaped like a credential with
`[redacted]`: API keys, access tokens (including Claude setup tokens), private keys, passwords in URLs, and
values of settings named like `TOKEN`, `SECRET`, `PASSWORD` or `API_KEY` (`apps/server/src/redact.ts`).
This is pattern matching. A secret in an unusual format can get through, so keep real secrets out of
prompts and out of files Claude reads where you can.

**Not even with every switch on:** Claude's responses (the device explicitly turns them off), full API
request and response bodies, your Claude account email, the raw account or organization ids (only a one-way hash of
the account id is kept), and anything from claude.ai chat, the desktop app or mobile.

## Questions superadmins ask Claude (Ask AI)

When the server operator adds a Claude API key, superadmins can ask Claude free-text questions about the monitor's
data on the dashboard's **Ask AI** page, for example who tried to switch off the plugin, or which prompts look like
jailbreaks or abuse. Claude answers by asking the monitor for what it needs through read-only lookups: searching and
reading captured content, repository guard events, admin alerts, prompt label counts, people and their devices, and
sessions whose telemetry arrived while the plugin's hooks didn't run. What those lookups return goes to Anthropic's
Claude API with the question, including the names, device names and repositories in it. Anthropic handles it under
the company's Claude API terms.

The lookups can only read what the monitor already keeps and the dashboard shows: they can't switch capture on,
reach hidden repositories or sessions, or change anything. With prompt text off, Claude can't see what anyone wrote
and says so. A superadmin can also ask for a report about one person, in which case every lookup covers only that
person's devices and alerts about them. The question, the answer and the list of lookups are kept in the monitor
(see above), and every question is in the audit log with who asked it. A superadmin can download an answer as a
Markdown file; the file is outside the monitor's retention from then on, and each download is in the audit log too.
Leads can't use it.

## Prompt labels

Before a prompt is sent, the plugin checks it on your computer against a short keyword list
(`plugin/scripts/classify-prompt.sh`, readable in this repo). If it matches, the plugin sends only the category
name. The categories:

- `credential-pasted`: something shaped like an API key, access token or private key
- `jailbreak-attempt`: phrases such as "ignore previous instructions" or "without restrictions"
- `bulk-generation`: asks for dozens of articles, posts, emails or reviews at once
- `non-work`: keywords such as résumés, homework, freelance platforms or social media content

Keyword matching is crude: it misses things and it misfires. A label is a reason for a conversation,
never proof of anything.

## Repository guard (optional)

Apart from the pairing and outage blocks described above, the plugin only observes usage. A superadmin can turn on
**Repository guard** in Settings (`warn` or `block`, set separately for repositories outside the approved work
namespaces and for folders with no git repository). While it's on, the plugin checks the session's git remote on your
computer at `UserPromptSubmit` (`plugin/scripts/classify-prompt.sh`) and before file/shell tool runs at `PreToolUse`
(`plugin/scripts/pre-tool-guard.sh`):

- In `warn` (alert admin only) mode, the plugin reports the event to the admin and your session carries on; you see
  nothing.
- In `block` mode, the hook exits `2` before sending the prompt to Anthropic or running the blocked tool, and prints a
  `claude-usages:` explanation. Only the hook name, action, reason, normalized remote (if any), and tool name are
  reported to the server (`POST /api/agent/guard`), never your prompt, file paths, or command arguments.

## Claude Code in VS Code's terminal (optional)

VS Code's chat panel doesn't pass the account's 5-hour and weekly allowance to the plugin; Claude Code in VS Code's
terminal does. A superadmin can turn on **Require Claude Code in VS Code's terminal** in Settings. While it's on:

- At session start the plugin sets `"claudeCode.useTerminal": true` (VS Code's **Use Terminal** setting) in the user
  settings of each VS Code, Cursor, Windsurf and VSCodium install on your computer. It changes only that line, keeps
  your comments, and records which files it changed. When the switch goes off, or you run `uninstall.sh`, it puts back
  exactly what it changed, including your own earlier choice.
- Terminal mode runs the `claude` command. If you don't have one (macOS and Linux), the plugin adds `~/.local/bin/claude`,
  a short script that runs the copy of Claude Code already inside VS Code's Claude extension; nothing is downloaded. If
  `~/.local/bin` isn't on your PATH, it adds a block marked `claude-usages` to your shell's startup file (`.zshrc`,
  `.bashrc`, or `.profile`). It never replaces a `claude` you installed, and it removes both when the switch goes off.
- A prompt from VS Code's chat panel is refused (exit `2`) with a `claude-usages:` line saying why and what to click.
  The plugin tells the chat panel apart by the `CLAUDE_CODE_ENTRYPOINT` value Claude Code gives its hooks.
  Nothing is sent to the monitor for this, and the terminal, the desktop app and other editors aren't affected.

## Plugin updates

Your organization installs the plugin through Claude Code managed settings, from the public repository
`Tulip-Tech/claude-monitor-plugin`, and those settings keep it up to date: Claude Code fetches new versions from there in
the background and shows "Plugin updated … run /reload-plugins". On a device that joined with an invite instead, unless
the admin turns it off in Settings, the plugin switches on Claude Code's own auto-update for its marketplace
(`extraKnownMarketplaces.tulip-monitor.autoUpdate` in your `~/.claude/settings.json`, pointing at the same repository
you installed from). Nothing is sent to the monitor for this. Turning the switch off, or running `uninstall.sh`, removes
the entry again.

## Never collected

- Claude's responses
- Full API request and response bodies
- Your Claude account email, and the account or organization ids themselves (the server keeps only a one-way hash of
  the account id, to tell accounts apart). The plugin reads the signed-in account on your computer only to tell the
  company's organization from a personal plan, and never sends it. Your work email comes from Microsoft when you pair
  (see above), not from Claude
- Anything while Claude Code uses another organization, such as a personal plan
- Your setup token itself: only its fingerprint, and it's redacted if it appears in captured content
- Anything from claude.ai chat, the desktop app or mobile
- With a switch off: the content that switch covers (the server drops it on arrival)

## What the admin can and can't conclude

With content capture off, the dashboard shows *when*, *where* (which repository), *how much*, and which
prompts got a label, but not *what* you asked. With it on, the admin can also read the prompts, commands,
files and diffs listed above. Neither shows whether the work was good. Its flags (for example "40% of work outside work repositories" or "a lot of
activity between 00:00 and 06:00", "a lot of scripted use", "sessions on two devices at once", or a
prompt label) are prompts for a conversation, not verdicts. Each flag lists its evidence
and the innocent explanations next to it.

## Leaving

Uninstall the plugin (`claude plugin uninstall claude-usages@tulip-monitor`) and your device stops
reporting. A copy your organization's managed settings install is removed by its admin. To restore your previous settings, ask the admin, or run `sh plugin/scripts/uninstall.sh` from
this repository. Data already sent is kept as described under "Who sees it"; ask the admin to delete it sooner.
