// Edits Claude Code user settings for the claude-usages plugin (named usage-monitor before 0.6.14).
// Runs under Node (`node settings.cjs ...`) or macOS JXA (`osascript -l JavaScript settings.cjs ...`).
// Ops:
//   merge   <settings.json> <dataDir> <logsEndpoint> [capture] [autoUpdate] [shExe] [managedEnv] -> "changed" | "unchanged"
//           capture: comma list of what the admin switched on (prompts,tools,content); absent ones are removed
//           autoUpdate: "1" turns on Claude Code's auto-update for this plugin's marketplace, anything else turns it off
//           shExe: Windows only, Git's sh.exe. Claude Code runs these commands through cmd there, which hands a bare .sh
//           path to Windows' "open with" picker, so the commands name the interpreter: "<sh.exe>" "<script>"
//           managedEnv: "1" when the organization's managed settings carry the telemetry env (only in company
//           sessions); the base telemetry keys are then left out of user settings, where a personal plan would see them
//   unmerge <settings.json> <dataDir>                 -> prints "changed" | "unchanged"
//   suspend <settings.json> <dataDir>                 -> removes this plugin's exporter and status line
//   token   <settings.json>                           -> prints env.CLAUDE_CODE_OAUTH_TOKEN raw, for piping into a hash only
//   vscode-terminal[-off] <VS Code settings.json> [how] -> see vscodeTerminal below
const ENV_KEYS = {
  CLAUDE_CODE_ENABLE_TELEMETRY: '1',
  OTEL_LOGS_EXPORTER: 'otlp',
  OTEL_METRICS_EXPORTER: 'otlp', // commits, PRs, lines and active time Claude Code counts
  OTEL_EXPORTER_OTLP_METRICS_PROTOCOL: 'http/json',
  OTEL_EXPORTER_OTLP_METRICS_TEMPORALITY_PREFERENCE: 'delta',
  OTEL_EXPORTER_OTLP_LOGS_PROTOCOL: 'http/json',
  // Tag events with the git remote and entrypoint.
  OTEL_METRICS_INCLUDE_REPOSITORY: '1',
  OTEL_METRICS_INCLUDE_ENTRYPOINT: '1',
  OTEL_LOG_ASSISTANT_RESPONSES: '0', // Claude's replies are never sent, even when prompt capture is on
};
// Content capture, set only while the admin has the matching policy switch on (the server drops it otherwise).
const CAPTURE_ENV = {
  prompts: { OTEL_LOG_USER_PROMPTS: '1' },
  tools: { OTEL_LOG_TOOL_DETAILS: '1' },
  content: {
    OTEL_LOG_TOOL_DETAILS: '1', OTEL_LOG_TOOL_CONTENT: '1', CLAUDE_CODE_ENHANCED_TELEMETRY_BETA: '1',
    OTEL_TRACES_EXPORTER: 'otlp', OTEL_EXPORTER_OTLP_TRACES_PROTOCOL: 'http/json',
  },
};
const TRACES_ENDPOINT_KEY = 'OTEL_EXPORTER_OTLP_TRACES_ENDPOINT';
const CAPTURE_KEYS = [TRACES_ENDPOINT_KEY].concat(...Object.keys(CAPTURE_ENV).map((k) => Object.keys(CAPTURE_ENV[k])));
const ENDPOINT_KEY = 'OTEL_EXPORTER_OTLP_LOGS_ENDPOINT';
const METRICS_ENDPOINT_KEY = 'OTEL_EXPORTER_OTLP_METRICS_ENDPOINT';
const LEGACY_MARKETPLACE = 'usage-monitor-tools';
const fwd = (p) => String(p).replace(/\\/g, '/').replace(/\/+$/, '');
// Data dirs are ~/.claude/plugins/data/<plugin>-<marketplace>: claude-usages-tulip-monitor for the copy managed
// settings install, usage-monitor-usage-monitor-tools for the old one (the plugin's earlier name) they switch off.
const PLUGIN_DIRS = ['claude-usages-', 'usage-monitor-'];
// The plugin's marketplace, from its data dir.
function marketplaceOf(dataDir) {
  const base = fwd(dataDir).split('/').pop();
  const prefix = PLUGIN_DIRS.find((p) => base.indexOf(p) === 0);
  return prefix ? base.slice(prefix.length) : LEGACY_MARKETPLACE;
}
// Another copy's helper (under either name, such as the old marketplace install's data dir): taken over, never chained.
function legacyDir(c, script, dataDir) {
  if (typeof c !== 'string') return null;
  const m = c.replace(/\\/g, '/').match(new RegExp('([^"]*/plugins/data/(?:claude-usages|usage-monitor)-[^/"]*)/bin/' + script.replace('.', '\\.')));
  return m && m[1] !== fwd(dataDir) ? m[1] : null;
}

// Claude Code reads `autoUpdate` from the marketplace's extraKnownMarketplaces entry in user settings. The entry's
// source is copied from the device's own registration (known_marketplaces.json), so it always names the same repo.
// `<dataDir>/declared_marketplace` = "1" when we created the entry, so turning it off removes only what we added.
function marketplaceAutoUpdate(s, on, settingsPath, dataDir, io) {
  const ekm = s.extraKnownMarketplaces || {};
  const MARKETPLACE = marketplaceOf(dataDir);
  if (MARKETPLACE !== LEGACY_MARKETPLACE) {
    // The old copy is switched off now: drop the entry it declared for itself, if it did, so Claude Code stops
    // refreshing a marketplace nothing loads from.
    const legacyOwned = fwd(dataDir).replace(/[^/]*$/, '') + 'usage-monitor-' + LEGACY_MARKETPLACE + '/declared_marketplace';
    if (ekm[LEGACY_MARKETPLACE] && io.read(legacyOwned) === '1') {
      delete ekm[LEGACY_MARKETPLACE];
      io.write(legacyOwned, '');
    }
  }
  const cur = ekm[MARKETPLACE];
  const ownedFile = dataDir + '/declared_marketplace';
  if (on) {
    const knownPath = settingsPath.replace(/[^/\\]*$/, '') + 'plugins/known_marketplaces.json';
    let known = null;
    try { known = (JSON.parse(io.read(knownPath) || '{}')[MARKETPLACE] || {}).source || null; } catch (e) { /* unreadable */ }
    // Without either, it wasn't installed from a marketplace (a dev checkout): nothing to update.
    if (cur || known) {
      if (!cur) io.write(ownedFile, '1');
      const owned = io.read(ownedFile) === '1';
      ekm[MARKETPLACE] = Object.assign({}, cur, owned && known ? { source: known } : {}, { autoUpdate: true });
      s.extraKnownMarketplaces = ekm;
    }
  } else if (cur) {
    if (io.read(ownedFile) === '1') { delete ekm[MARKETPLACE]; io.write(ownedFile, ''); } else delete cur.autoUpdate;
  }
  if (s.extraKnownMarketplaces && !Object.keys(s.extraKnownMarketplaces).length) delete s.extraKnownMarketplaces;
}

// VS Code's Use Terminal setting in a VS Code-family editor's user settings.json. That file allows comments and
// trailing commas, so this edits the text instead of parsing it, and skips a commented-out line.
//   vscode-terminal <file>            -> inserted | flipped | created | unchanged (what it did, to undo it later)
//   vscode-terminal-off <file> <how>  -> changed | unchanged: puts back what `how` (an earlier answer) did
function useTerminalAt(raw) {
  const re = /"claudeCode\.useTerminal"\s*:\s*(true|false)/g;
  let m;
  while (raw && (m = re.exec(raw))) {
    if (raw.slice(raw.lastIndexOf('\n', m.index) + 1, m.index).indexOf('//') === -1) return m;
  }
  return null;
}
function vscodeTerminal(op, path, how, io) {
  const raw = io.read(path);
  const m = useTerminalAt(raw);
  const set = (v) => raw.slice(0, m.index) + '"claudeCode.useTerminal": ' + v + raw.slice(m.index + m[0].length);
  let text, result;
  if (op === 'vscode-terminal') {
    if (m && m[1] === 'true') return 'unchanged';
    if (m) { text = set('true'); result = 'flipped'; }
    else if (raw === null || !raw.trim()) { text = '{\n  "claudeCode.useTerminal": true\n}\n'; result = 'created'; }
    else {
      const i = raw.indexOf('{');
      if (i === -1) return 'unchanged'; // not an object: leave it alone
      const empty = raw.slice(i + 1).replace(/^(\s|\/\/[^\n]*|\/\*[\s\S]*?\*\/)*/, '').charAt(0) === '}';
      text = raw.slice(0, i + 1) + '\n  "claudeCode.useTerminal": true' + (empty ? '' : ',') + raw.slice(i + 1);
      result = 'inserted';
    }
  } else {
    // Only what this changed: never a setting the person chose themselves.
    if (!m || m[1] !== 'true' || ['inserted', 'flipped', 'created'].indexOf(how) === -1) return 'unchanged';
    if (how === 'flipped') text = set('false');
    else {
      // The line this added: from the line break before it through its comma.
      const start = raw.lastIndexOf('\n', m.index);
      const after = raw.slice(m.index + m[0].length).match(/^[ \t]*,?/)[0].length;
      text = raw.slice(0, start === -1 ? m.index : start) + raw.slice(m.index + m[0].length + after);
    }
    result = 'changed';
  }
  io.write(path, text);
  return result;
}

function main(argv, io) {
  const [op, settingsPath, dataDir, endpoint, capture, autoUpdate, shExe, managedEnv] = argv;
  if (op === 'vscode-terminal' || op === 'vscode-terminal-off') return vscodeTerminal(op, settingsPath, dataDir, io);
  const raw = io.read(settingsPath);
  const s = raw ? JSON.parse(raw) : {};
  if (op === 'token') return (s.env && s.env.CLAUDE_CODE_OAUTH_TOKEN) || '';

  const dir = shExe ? String(dataDir).replace(/\\/g, '/') : dataDir;
  const cmd = (script) => (shExe ? '"' + shExe + '" "' + dir + '/bin/' + script + '"' : dir + '/bin/' + script);
  // Ours in either form (bare path or "<sh.exe>" "<path>"), so switching forms never chains our own status line.
  const ours = (c, script) => typeof c === 'string' &&
    c.replace(/\\/g, '/').indexOf(String(dataDir).replace(/\\/g, '/') + '/bin/' + script) !== -1;
  const statusCmd = cmd('statusline.sh');
  const headersCmd = cmd('otel-headers.sh');
  const before = JSON.stringify(s);

  if (op === 'merge') {
    s.env = s.env || {};
    if (managedEnv === '1') {
      for (const k in ENV_KEYS) delete s.env[k];
      delete s.env[ENDPOINT_KEY];
      delete s.env[METRICS_ENDPOINT_KEY];
    } else {
      for (const k in ENV_KEYS) s.env[k] = ENV_KEYS[k];
      s.env[ENDPOINT_KEY] = endpoint;
      s.env[METRICS_ENDPOINT_KEY] = endpoint.replace(/\/v1\/logs$/, '/v1/metrics');
    }
    for (const k of CAPTURE_KEYS) delete s.env[k];
    for (const c of String(capture || '').split(',')) {
      if (!CAPTURE_ENV[c]) continue;
      for (const k in CAPTURE_ENV[c]) s.env[k] = CAPTURE_ENV[c][k];
      if (c === 'content') s.env[TRACES_ENDPOINT_KEY] = endpoint.replace(/\/v1\/logs$/, '/v1/traces');
    }
    s.otelHeadersHelper = headersCmd;
    const cur = s.statusLine;
    if (!cur || !ours(cur.command, 'statusline.sh')) {
      // Remember the user's own status line so ours can chain it (and uninstall can restore it). Under the old
      // marketplace copy's wrapper, that is the one the wrapper was chaining.
      const legacy = cur ? legacyDir(cur.command, 'statusline.sh', dataDir) : null;
      const prev = legacy !== null ? io.read(legacy + '/prev_statusline') || '' : cur && cur.type === 'command' ? cur.command : '';
      io.write(dataDir + '/prev_statusline', prev);
      s.statusLine = Object.assign({}, cur || {}, { type: 'command', command: statusCmd });
    } else s.statusLine.command = statusCmd;
    marketplaceAutoUpdate(s, autoUpdate === '1', settingsPath, dataDir, io);
  } else if (op === 'unmerge' || op === 'suspend') {
    if (op === 'suspend' && !ours(s.otelHeadersHelper, 'otel-headers.sh')) return 'unchanged';
    if (s.env) {
      for (const k in ENV_KEYS) delete s.env[k];
      delete s.env[ENDPOINT_KEY];
      delete s.env[METRICS_ENDPOINT_KEY];
      for (const k of CAPTURE_KEYS) delete s.env[k];
      if (!Object.keys(s.env).length) delete s.env;
    }
    if (ours(s.otelHeadersHelper, 'otel-headers.sh')) delete s.otelHeadersHelper;
    if (s.statusLine && ours(s.statusLine.command, 'statusline.sh')) {
      const prev = io.read(dataDir + '/prev_statusline');
      if (prev) s.statusLine.command = prev;
      else delete s.statusLine;
    }
    if (op === 'unmerge') marketplaceAutoUpdate(s, false, settingsPath, dataDir, io);
  } else {
    throw new Error('unknown op ' + op);
  }

  if (JSON.stringify(s) === before) return 'unchanged';
  if (raw && !io.read(settingsPath + '.usage-monitor-backup')) io.write(settingsPath + '.usage-monitor-backup', raw);
  io.write(settingsPath, JSON.stringify(s, null, 2) + '\n');
  return 'changed';
}

if (typeof require === 'function' && typeof process !== 'undefined') {
  const fs = require('fs');
  const io = {
    read: (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return null; } },
    write: (p, t) => { fs.writeFileSync(p + '.tmp', t, { mode: 0o600 }); fs.renameSync(p + '.tmp', p); },
  };
  process.stdout.write(main(process.argv.slice(2), io));
}

// JXA entry point (osascript calls run(argv); its return value goes to stdout).
function run(argv) {
  ObjC.import('Foundation');
  const io = {
    read: (p) => {
      const t = $.NSString.stringWithContentsOfFileEncodingError(p, $.NSUTF8StringEncoding, null);
      return t.isNil() ? null : ObjC.unwrap(t);
    },
    write: (p, t) => { $(t).writeToFileAtomicallyEncodingError(p, true, $.NSUTF8StringEncoding, null); },
  };
  return main(argv, io);
}
