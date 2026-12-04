// A scripted saltty. Keys follow LeaderController.swift, CopyMode.swift and Hints.swift.
const root = document.getElementById('demo');

const term = (name, lines, status) => ({ kind: 'terminal', name, lines, status });
const browser = url => ({ kind: 'browser', url });
const row = (a, b, ratio = 0.5) => ({ dir: 'row', ratio, a, b });
const col = (a, b, ratio = 0.5) => ({ dir: 'column', ratio, a, b });
const shell = () => term('zsh', ['❯ ']);

function initial() {
  const agent = term('claude', [
    '> fix the sign-in button',
    '',
    '• Read src/auth/Login.tsx:42',
    '• Edited the click handler',
    '• saltty browser click e3',
    '  signed in, no console errors',
    '',
    '✳ Running tests…',
  ], 'running');
  const server = term('zsh', [
    '❯ git log --oneline -2',
    '9f3c2a1 Add sign-in form',
    '4be07d9 Set up routes',
    '❯ npm run dev',
    'ready on http://localhost:3000',
  ]);
  const waiting = term('claude', [
    '> add a rate limit to /login',
    '',
    '• Edited server/limit.ts:18',
    '',
    'Run the migration? (y/n)',
  ], 'waiting');
  const logs = term('zsh', ['❯ tail -f logs/api.log', 'POST /login 200 12ms']);
  const docs = term('claude', ['> update the README', '', '• Edited README.md:7', '✓ Done'], 'done');

  const tabs = [
    { name: 'web', tree: row(agent, col(browser('localhost:3000'), server, 0.55)), focused: agent },
    { name: 'api', tree: row(waiting, logs, 0.6), focused: waiting },
    { name: 'docs', tree: docs, focused: docs },
  ];
  return { tabs, current: 0, waiting: null, copy: null, hints: null, back: null, message: '' };
}

let s = initial();
let panel = false;
let panelTimer;

const tab = () => s.tabs[s.current];
const panesIn = node => node.dir ? [...panesIn(node.a), ...panesIn(node.b)] : [node];

// Tree edits

function replace(node, target, next) {
  if (node === target) return next;
  if (node.dir) {
    node.a = replace(node.a, target, next);
    node.b = replace(node.b, target, next);
  }
  return node;
}

function remove(node, target) {
  if (node === target) return null;
  if (!node.dir) return node;
  const a = remove(node.a, target), b = remove(node.b, target);
  if (!a || !b) return a || b;
  return Object.assign(node, { a, b });
}

const axis = d => d === 'h' || d === 'l' ? 'row' : 'column';
const forward = d => d === 'l' || d === 'j';

function split(d, pane = shell()) {
  const old = tab().focused;
  const pair = forward(d) ? [old, pane] : [pane, old];
  tab().tree = replace(tab().tree, old, { dir: axis(d), ratio: 0.5, a: pair[0], b: pair[1] });
  tab().focused = pane;
}

// The nearest divider on that side of the pane.
function divider(node, pane, d) {
  if (!node.dir) return null;
  const inA = panesIn(node.a).includes(pane);
  if (!inA && !panesIn(node.b).includes(pane)) return null;
  return divider(inA ? node.a : node.b, pane, d)
    || (node.dir === axis(d) && inA === forward(d) ? node : null);
}

function focusToward(d) {
  const rect = p => root.querySelector(`[data-pane="${panesIn(tab().tree).indexOf(p)}"]`).getBoundingClientRect();
  const from = rect(tab().focused);
  const found = panesIn(tab().tree).map(p => {
    const r = rect(p);
    const x = d === 'h' || d === 'l';
    const edge = { h: from.left - r.right, l: r.left - from.right, k: from.top - r.bottom, j: r.top - from.bottom }[d];
    const overlaps = x ? r.top < from.bottom && r.bottom > from.top : r.left < from.right && r.right > from.left;
    const center = x ? Math.abs(r.top + r.bottom - from.top - from.bottom) : Math.abs(r.left + r.right - from.left - from.right);
    return { p, edge, center, ok: p !== tab().focused && overlaps && edge >= -1 };
  }).filter(c => c.ok).sort((a, b) => a.edge - b.edge || a.center - b.center)[0];
  if (found) tab().focused = found.p;
}

function close() {
  const t = tab();
  const index = panesIn(t.tree).indexOf(t.focused);
  t.tree = remove(t.tree, t.focused);
  // A tab always keeps a terminal.
  if (t.tree && panesIn(t.tree).some(p => p.kind === 'terminal')) {
    const left = panesIn(t.tree);
    t.focused = left[Math.min(index, left.length - 1)];
    return;
  }
  s.tabs.splice(s.current, 1);
  if (!s.tabs.length) s = initial();
  s.current = Math.min(s.current, s.tabs.length - 1);
}

// Agents

function jumpTo(pane) {
  s.current = s.tabs.findIndex(t => panesIn(t.tree).includes(pane));
  tab().focused = pane;
}

function nextWaiting() {
  const all = s.tabs.flatMap(t => panesIn(t.tree));
  const start = all.indexOf(tab().focused);
  const next = all.map((_, i) => all[(start + i + 1) % all.length]).find(p => p.status === 'waiting');
  if (!next) return;
  s.back = tab().focused;
  jumpTo(next);
}

function jumpBack() {
  if (!s.back || !s.tabs.some(t => panesIn(t.tree).includes(s.back))) return;
  const here = tab().focused;
  jumpTo(s.back);
  s.back = here;
}

// Leader

const leaderHints = [
  ['h j k l', 'focus pane'], ['w', 'close pane'], ['t', 'new tab'], ['1–9', 'go to tab'],
  ['[', 'copy mode'], ['f', 'hints'], ['a', 'next waiting agent'], ['o', 'back'],
  ['s', '+split'], ['r', '+resize pane'],
];
const hintsFor = {
  leader: leaderHints,
  split: [['h', 'split left'], ['j', 'split down'], ['k', 'split up'], ['l', 'split right']],
  resize: [['h', 'edge left'], ['j', 'edge down'], ['k', 'edge up'], ['l', 'edge right']],
};

function setWaiting(waiting) {
  s.waiting = waiting;
  clearTimeout(panelTimer);
  if (!waiting) panel = false;
  // Only after a pause, so the panel never flashes for someone typing fast.
  else if (!panel) panelTimer = setTimeout(() => { panel = true; render(); }, 400);
}

function leaderKey(key) {
  const direction = 'hjkl'.includes(key) && key.length === 1;
  if (s.waiting === 'resize') {
    if (!direction) return setWaiting(null);
    const node = divider(tab().tree, tab().focused, key);
    if (node) node.ratio = Math.min(0.85, Math.max(0.15, node.ratio + (forward(key) ? 0.05 : -0.05)));
    return;
  }
  const waiting = s.waiting;
  setWaiting(null);
  if (waiting === 'split') {
    if (direction) split(key);
    return;
  }
  if (key === 's') return setWaiting('split');
  if (key === 'r') return setWaiting('resize');
  if (!['h', 'j', 'k', 'l', 'w', 't', '[', 'f', 'a', 'o'].includes(key) && !/^[1-9]$/.test(key)) return;
  // Any saltty key leaves copy mode and hints first.
  s.copy = s.hints = null;
  s.message = '';
  if (direction) focusToward(key);
  else if (/^[1-9]$/.test(key)) { if (s.tabs[key - 1]) s.current = key - 1; }
  else if (key === 'w') close();
  else if (key === 't') {
    const pane = shell();
    s.tabs.push({ name: 'new', tree: pane, focused: pane });
    s.current = s.tabs.length - 1;
  } else if (key === '[') startCopy();
  else if (key === 'f') startHints();
  else if (key === 'a') nextWaiting();
  else if (key === 'o') jumpBack();
}

// Copy mode

function startCopy() {
  const pane = tab().focused;
  if (pane.kind !== 'terminal') return;
  s.copy = { pane, row: pane.lines.length - 1, col: 0, anchor: null, line: false, typing: null, query: '', g: false };
}

// Every word start (a run of non-blanks) or end, in reading order.
const words = (lines, end) => lines.flatMap((line, row) =>
  [...line.matchAll(/\S+/g)].map(m => ({ row, col: m.index + (end ? m[0].length - 1 : 0) })));
const after = (a, b) => a.row > b.row || (a.row === b.row && a.col > b.col);

function search(c, forwards) {
  const found = c.pane.lines.flatMap((line, row) => {
    const hay = c.query === c.query.toLowerCase() ? line.toLowerCase() : line;
    const cols = [];
    for (let i = hay.indexOf(c.query); c.query && i >= 0; i = hay.indexOf(c.query, i + 1)) cols.push({ row, col: i });
    return cols;
  });
  const next = forwards ? found.find(m => after(m, c)) || found[0]
    : found.findLast(m => after(c, m)) || found.at(-1);
  if (next) Object.assign(c, next);
}

function copyKey(key) {
  const c = s.copy, lines = c.pane.lines;
  const move = to => { if (to) Object.assign(c, to); };
  s.message = '';
  if (c.typing !== null) {
    if (key === 'Escape') c.typing = null;
    else if (key === 'Enter') { c.query = c.typing || c.query; c.typing = null; search(c, true); }
    else if (key === 'Backspace') c.typing = c.typing.slice(0, -1);
    else if (key.length === 1) c.typing += key;
    return;
  }
  if (c.g) {
    c.g = false;
    if (key === 'g') c.row = 0;
  } else if (key === 'Escape' || key === 'q') {
    if (!c.anchor) { s.copy = null; return; }
    c.anchor = null;
  } else if (key === 'h') c.col--;
  else if (key === 'l') c.col++;
  else if (key === 'j') c.row++;
  else if (key === 'k') c.row--;
  else if (key === '0') c.col = 0;
  else if (key === '^') c.col = Math.max(0, lines[c.row].search(/\S/));
  else if (key === '$') c.col = lines[c.row].length - 1;
  else if (key === 'w') move(words(lines).find(w => after(w, c)));
  else if (key === 'b') move(words(lines).findLast(w => after(c, w)));
  else if (key === 'e') move(words(lines, true).find(w => after(w, c)));
  else if (key === 'g') c.g = true;
  else if (key === 'G') c.row = lines.length - 1;
  else if (key === 'v' || key === 'V') {
    const line = key === 'V';
    c.anchor = c.anchor && c.line === line ? null : c.anchor || { row: c.row, col: c.col };
    c.line = line;
  } else if (key === 'y' && c.anchor) {
    const [start, end] = selection(c);
    const picked = lines.slice(start.row, end.row + 1);
    if (!c.line) {
      picked[picked.length - 1] = picked.at(-1).slice(0, end.col + 1);
      picked[0] = picked[0].slice(start.col);
    }
    s.message = `yanked: ${picked.join(' ⏎ ')}`;
    s.copy = null;
    return;
  } else if (key === '/') c.typing = '';
  else if (key === 'n') search(c, true);
  else if (key === 'N') search(c, false);
  c.row = Math.min(Math.max(c.row, 0), lines.length - 1);
  c.col = Math.min(Math.max(c.col, 0), Math.max(lines[c.row].length - 1, 0));
}

const selection = c => [c.anchor, { row: c.row, col: c.col }].sort((a, b) => after(a, b) ? 1 : -1);

// Hints

const patterns = [
  ['url', /https?:\/\/[^\s<>"'`]+/g],
  ['path', /(?<![\w.~@+/-])(?:(?:[\w.~@+-]*\/)+[\w.@+-]+|[\w.@+-]+\.\w+(?=:\d))(?::\d+){0,2}/g],
  ['hash', /\b(?=[a-f]*\d)(?=\d*[a-f])[0-9a-f]{7,40}\b/g],
];

function startHints() {
  const labels = 'asdfjklghweruio';
  const found = [];
  for (const pane of panesIn(tab().tree).filter(p => p.kind === 'terminal')) {
    pane.lines.forEach((line, row) => {
      for (const [kind, regex] of patterns) {
        for (const m of line.matchAll(regex)) {
          const taken = found.some(f => f.pane === pane && f.row === row && m.index < f.col + f.text.length && f.col < m.index + m[0].length);
          if (!taken) found.push({ pane, row, col: m.index, text: m[0], kind });
        }
      }
    });
  }
  s.hints = found.slice(0, labels.length).map((f, i) => ({ ...f, label: labels[i] }));
}

function hintKey(key) {
  if (key === 'Escape') { s.hints = null; return; }
  const hit = s.hints.find(h => h.label === key.toLowerCase());
  if (!hit) return;
  s.hints = null;
  // ⇧ + label copies, and so does picking a hash.
  if (key !== key.toLowerCase() || hit.kind === 'hash') s.message = `copied: ${hit.text}`;
  else if (hit.kind === 'url') {
    const page = panesIn(tab().tree).find(p => p.kind === 'browser');
    const url = hit.text.replace(/^https?:\/\//, '');
    if (page) page.url = url;
    else { tab().focused = hit.pane; split('l', browser(url)); tab().focused = hit.pane; }
    s.message = `opened: ${hit.text}`;
  } else {
    const [file, line] = hit.text.split(':');
    tab().focused = hit.pane;
    split('l', term('nvim', [`❯ nvim ${line ? `+${line} ` : ''}${file}`]));
  }
}

// Drawing

const escape = text => text.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
const button = (key, label = key) => `<button data-key="${escape(key)}">${escape(label)}</button>`;
const dot = status => status ? `<span class="dot ${status}"></span>` : '';

function color(line) {
  if (line.startsWith('❯')) return 'w';
  if (line.startsWith('✓') || line.startsWith('ready')) return 'g';
  if (line.startsWith('✳')) return 'p';
  if (line.endsWith('(y/n)')) return 'y';
  return '';
}

// One class per character, so the cursor, selection and hint labels can sit anywhere.
function drawLine(pane, line, r) {
  const chars = [...line, ' '];
  const classes = chars.map((c, i) => i === 0 && c === '❯' ? 'g' : color(line));
  const c = s.copy?.pane === pane ? s.copy : null;
  if (c?.anchor) {
    const [start, end] = selection(c);
    chars.forEach((_, i) => {
      const inside = c.line ? r >= start.row && r <= end.row
        : !after(start, { row: r, col: i }) && !after({ row: r, col: i }, end);
      if (inside) classes[i] += ' sel';
    });
  }
  if (c && c.row === r) classes[c.col] += ' cursor';
  for (const h of s.hints || []) {
    if (h.pane !== pane || h.row !== r) continue;
    for (let i = h.col; i < h.col + h.text.length; i++) classes[i] = 'target';
    chars[h.col] = h.label;
    classes[h.col] = 'label';
  }
  if (!c && pane === tab().focused && r === pane.lines.length - 1 && line === '❯ ') classes[2] = 'cursor';
  return chars.map((ch, i) => classes[i] === 'label'
    ? `<button class="label" data-key="${ch}">${ch}</button>`
    : `<span class="${classes[i]}">${escape(ch)}</span>`).join('');
}

function drawPane(pane) {
  const all = panesIn(tab().tree);
  const i = all.indexOf(pane);
  const title = pane.kind === 'browser' ? `‹ › ↻ &nbsp;${escape(pane.url)}` : `<span class="w">${i + 1}</span> ${dot(pane.status)}${pane.name}`;
  const body = pane.kind === 'browser'
    ? '<div class="page"><h3>Welcome back</h3><div></div><div></div><div class="cta">Sign in</div></div>'
    : `<pre>${pane.lines.map((line, r) => drawLine(pane, line, r)).join('\n')}</pre>`;
  return `<div class="pane${pane === tab().focused ? ' on' : ''}" data-pane="${i}">
    ${all.length > 1 ? `<div class="head">${title}</div>` : ''}${body}</div>`;
}

function drawTree(node, grow = 1) {
  const inner = node.dir
    ? `<div class="split ${node.dir}">${drawTree(node.a, node.ratio)}${drawTree(node.b, 1 - node.ratio)}</div>`
    : drawPane(node);
  return `<div class="slot" style="flex-grow: ${grow}">${inner}</div>`;
}

function drawStatus() {
  let mode = s.waiting?.toUpperCase() || (s.hints ? 'HINT' : s.copy ? 'COPY' : 'TERM');
  const count = panesIn(tab().tree).length;
  let info = s.message || `${tab().name} · ${count} ${count === 1 ? 'pane' : 'panes'}`;
  let keys = button('Meta', '⌘') + ' tap for keys';
  if (s.copy?.typing != null) info = `/${s.copy.typing}`;
  if (mode === 'COPY') keys = ['h', 'j', 'k', 'l', 'w', 'v', 'y', '/', 'n'].map(k => button(k)).join('') + button('Escape', 'esc');
  if (mode === 'HINT') keys = 'type a label · ⇧ copies ' + button('Escape', 'esc');
  if (s.waiting) keys = 'waiting for key ' + button('Escape', 'esc');
  return `<span class="badge${mode === 'TERM' ? '' : ' hot'}">${mode}</span><span class="info">${escape(info)}</span><span class="right">${keys}</span>`;
}

function drawPanel() {
  if (!panel) return '';
  const rows = hintsFor[s.waiting].map(([keys, action]) =>
    `<div class="${action.startsWith('+') ? 'p' : 'y'}">${keys === '1–9' ? keys : keys.split(' ').map(k => button(k)).join('')} <span>→ ${action}</span></div>`);
  return `<div class="whichkey">${rows.join('')}</div>`;
}

function render() {
  const urgency = ['waiting', 'running', 'done'];
  const tabs = s.tabs.map((t, i) => {
    const status = urgency.find(u => panesIn(t.tree).some(p => p.status === u));
    return `<button class="tab${i === s.current ? ' on' : ''}" data-tab="${i}">${dot(status)}${t.name}</button>`;
  });
  root.innerHTML = `
    <div class="bar"><span class="light"></span><span class="light"></span><span class="light"></span>${tabs.join('')}<span class="right">main</span></div>
    <div class="body${panel ? ' faded' : ''}">${drawTree(tab().tree)}${drawPanel()}</div>
    <div class="bar status">${drawStatus()}</div>`;
}

// Input

function press(key) {
  if (key === 'Meta') {
    s.message = '';
    setWaiting(s.waiting ? null : 'leader');
  } else if (s.waiting) leaderKey(key);
  else if (s.hints) hintKey(key);
  else if (s.copy) copyKey(key);
  else return false;
  render();
  return true;
}

// A tap is a quick press and release of ⌘ with nothing in between.
let tapStart = null;
root.addEventListener('keydown', e => {
  if (e.key === 'Meta') { tapStart = e.timeStamp; return; }
  tapStart = null;
  // ⌘ chords stay with the browser.
  if (e.metaKey || e.ctrlKey || e.altKey || e.key === 'Shift') return;
  if (press(e.key)) e.preventDefault();
});
root.addEventListener('keyup', e => {
  if (e.key === 'Meta' && tapStart !== null && e.timeStamp - tapStart < 300) press('Meta');
  if (e.key === 'Meta') tapStart = null;
});
root.addEventListener('blur', () => { tapStart = null; });
root.addEventListener('mousedown', e => {
  tapStart = null;
  e.preventDefault();
  root.focus({ preventScroll: true });
});
root.addEventListener('click', e => {
  const key = e.target.closest('[data-key]');
  const t = e.target.closest('[data-tab]');
  const pane = e.target.closest('[data-pane]');
  root.focus({ preventScroll: true });
  if (key) return press(key.dataset.key);
  if (t) s.current = Number(t.dataset.tab);
  else if (pane) tab().focused = panesIn(tab().tree)[pane.dataset.pane];
  else return;
  s.copy = s.hints = null;
  s.message = '';
  setWaiting(null);
  render();
});
document.getElementById('reset').addEventListener('click', () => {
  setWaiting(null);
  s = initial();
  render();
});

render();
