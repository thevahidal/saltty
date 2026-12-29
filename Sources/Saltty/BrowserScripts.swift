// JavaScript run in browser panes. Each is a function body for `callAsyncJavaScript`.
enum BrowserScripts {
    // Injected before every page loads: forwards console output and errors to saltty.
    static let console = #"""
    (() => {
      const send = (level, args) => {
        try {
          const text = args.map(a => typeof a === 'string' ? a : (() => { try { return JSON.stringify(a) } catch { return String(a) } })()).join(' ');
          window.webkit.messageHandlers.saltty.postMessage({ level, text });
        } catch {}
      };
      for (const level of ['log', 'info', 'warn', 'error', 'debug']) {
        const original = console[level];
        console[level] = (...args) => { send(level, args); original.apply(console, args); };
      }
      addEventListener('error', e => send('error', [(e.error ? String(e.error) : e.message) + (e.filename ? ` (${e.filename}:${e.lineno})` : '')]));
      addEventListener('unhandledrejection', e => send('error', ['Unhandled rejection: ' + (e.reason && e.reason.stack || e.reason)]));
    })();
    """#

    // Find in page. Highlights cover the matches without touching the page's own elements.
    static let findText = #"""
    (() => {
      const most = 1000;
      const sheet = new CSSStyleSheet();
      sheet.replaceSync(`::highlight(saltty-find) { background-color: #E5B56766 }
        ::highlight(saltty-found) { background-color: #E5B567; color: #0C0C0D }`);
      let current = null;

      // The page's text, with a mark no search can match between blocks, and where each piece of it starts.
      function read() {
        const nodes = [], starts = [], blocks = new Map(), shown = new Map();
        const cached = (map, el, make) => { if (!map.has(el)) map.set(el, make(el)); return map.get(el); };
        const block = el => cached(blocks, el, el => !el.parentElement || !/^(inline|contents)/.test(getComputedStyle(el).display) ? el : block(el.parentElement));
        const visible = el => cached(shown, el, el => !el.closest('script,style,noscript,template,textarea,select')
          && (el.checkVisibility ? el.checkVisibility({ visibilityProperty: true }) : el.getClientRects().length > 0));
        let text = '', last = null;
        const walker = document.createTreeWalker(document.body ?? document.documentElement, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);
        for (let node = walker.nextNode(); node; node = walker.nextNode()) {
          if (node.nodeType === 1) { if (node.tagName === 'BR') last = null; continue; }
          if (!visible(node.parentElement)) continue;
          const inside = block(node.parentElement);
          if (inside !== last) text += '\0';
          last = inside;
          nodes.push(node);
          starts.push(text.length);
          text += node.data;
        }
        return { text, nodes, starts };
      }

      function matches(query) {
        const { text, nodes, starts } = read(), found = [];
        // As in copy mode, a capital letter makes case count.
        const pattern = query.trim().replace(/[.*+?^${}()|[\]\\\/]/g, '\\$&').replace(/\s+/g, '\\s+');
        let n = 0;
        for (const match of text.matchAll(new RegExp(pattern, query === query.toLowerCase() ? 'giu' : 'gu'))) {
          if (found.length === most) return { found, more: true };
          const end = match.index + match[0].length;
          while (starts[n + 1] <= match.index) n++;
          let m = n;
          while (starts[m + 1] < end) m++;
          const range = document.createRange();
          range.setStart(nodes[n], match.index - starts[n]);
          range.setEnd(nodes[m], end - starts[m]);
          found.push(range);
        }
        return { found, more: false };
      }

      // Scrolls whatever holds the match, and the page, until it's in the middle, if it isn't in view.
      function reveal(range) {
        const page = document.scrollingElement;
        for (let el = range.startContainer.parentElement; el; el = el.parentElement) {
          if (el !== page && !/auto|scroll/.test(getComputedStyle(el).overflow)) continue;
          const r = range.getBoundingClientRect();
          const box = el === page ? { top: 0, left: 0, bottom: innerHeight, right: innerWidth } : el.getBoundingClientRect();
          // Room for a header that stays put.
          const edge = Math.min(80, (box.bottom - box.top) / 4);
          const top = r.top < box.top + edge || r.bottom > box.bottom - edge ? (r.top + r.bottom - box.top - box.bottom) / 2 : 0;
          const left = r.left < box.left || r.right > box.right ? (r.left + r.right - box.left - box.right) / 2 : 0;
          if (top || left) el.scrollBy({ top, left, behavior: 'instant' });
        }
      }

      function clear() {
        CSS.highlights?.delete('saltty-find');
        CSS.highlights?.delete('saltty-found');
        current = null;
      }

      globalThis.salttyFind = {
        text: '',
        clear,
        // `step` is 1 or -1 to move on; 0 keeps the match a longer or shorter word still has.
        run(text, step) {
          this.text = text;
          const { found, more } = text.trim() ? matches(text) : { found: [], more: false };
          if (!found.length) { clear(); return { index: 0, count: 0 }; }
          const from = current?.startContainer.isConnected ? current : null;
          const place = range => range.compareBoundaryPoints(Range.START_TO_START, from);
          let index = !from ? found.findIndex(range => range.getBoundingClientRect().top >= 0)
            : step < 0 ? found.findLastIndex(range => place(range) < 0)
            : found.findIndex(range => place(range) >= step);
          if (index < 0) index = step < 0 ? found.length - 1 : 0;
          current = found[index];
          if (window.Highlight) {
            if (!document.adoptedStyleSheets.includes(sheet)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
            const on = new Highlight(current);
            on.priority = 1;
            CSS.highlights.set('saltty-find', new Highlight(...found));
            CSS.highlights.set('saltty-found', on);
          } else {
            getSelection().setBaseAndExtent(current.startContainer, current.startOffset, current.endContainer, current.endOffset);
          }
          reveal(current);
          return { index: index + 1, count: found.length, more };
        },
        // Focuses the link the match is in, so ⏎ opens it.
        land() {
          if (!current) return;
          document.activeElement?.blur();
          const link = current.startContainer.parentElement.closest('a[href],button,summary,[tabindex]:not([tabindex="-1"])');
          link?.focus({ preventScroll: true });
        },
        // What Tab reaches from a match in plain text, where the page would start from its top.
        beside(back) {
          if (!current || document.activeElement !== document.body) return;
          const all = [...document.querySelectorAll('a[href],button,input,textarea,select,summary,[tabindex],[contenteditable=true]')]
            .filter(el => el.tabIndex >= 0 && !el.disabled && el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden');
          return back ? all.findLast(el => current.comparePoint(el, 0) < 0) : all.find(el => current.comparePoint(el, 0) > 0);
        },
        current: () => current?.toString(),
      };
    })();
    """#

    // Vim's keys for any page: scroll, and letters on links. `i` gives the page its own keys back until esc.
    static let vimKeys = #"""
    (() => {
      if (location.protocol === 'saltty-review:') return;
      const letters = 'asdfjklghweruio';
      let hints = null, typed = '', behind = false, off = false, g = false;
      // A closed shadow root hides what has focus in it, so the page keeps its keys.
      const sealed = el => el !== document.body && !el.shadowRoot && (el.tagName.includes('-') || el.tabIndex < 0 && !el.hasAttribute('tabindex'));
      const editing = el => el && (sealed(el) || el.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName) && !/^(button|checkbox|radio|submit|reset|range|color|file|image)$/.test(el.type));
      const focused = () => { let el = document.activeElement; while (el?.shadowRoot?.activeElement) el = el.shadowRoot.activeElement; return el; };
      // What scrolls: the page, or the biggest scrolling part of an app that fills the window.
      const scroller = () => {
        const page = document.scrollingElement;
        if (page && page.scrollHeight > innerHeight + 1) return page;
        for (let el = document.elementFromPoint(innerWidth / 2, innerHeight / 2); el; el = el.parentElement)
          if (el.scrollHeight > el.clientHeight + 1 && /auto|scroll/.test(getComputedStyle(el).overflowY)) return el;
        return page;
      };
      const scroll = by => scroller()?.scrollBy({ top: by, behavior: Math.abs(by) > 100 ? 'smooth' : 'instant' });
      const end = () => { hints?.box.remove(); hints = null; typed = ''; };
      const find = step => webkit.messageHandlers.salttyFind.postMessage(step);
      // Only while Tab moves around, so pages keep their own look.
      const ring = new CSSStyleSheet();
      ring.replaceSync(':focus { outline: 2px solid #E5B567 !important; outline-offset: 2px !important }');
      const showRing = on => {
        const others = document.adoptedStyleSheets.filter(sheet => sheet !== ring);
        if (on || others.length < document.adoptedStyleSheets.length) document.adoptedStyleSheets = on ? [...others, ring] : others;
      };

      function start() {
        const found = [...document.querySelectorAll('a[href],button,input:not([type=hidden]),textarea,select,summary,[role=button],[role=link],[role=tab],[role=menuitem],[role=checkbox],[contenteditable=true],[onclick]')].filter(el => {
          const r = el.getBoundingClientRect();
          return r.width > 2 && r.height > 2 && r.bottom > 0 && r.right > 0 && r.top < innerHeight && r.left < innerWidth && !el.disabled && getComputedStyle(el).visibility !== 'hidden';
        }).slice(0, letters.length ** 2);
        if (!found.length) return;
        const box = document.createElement('div');
        box.style.cssText = 'all:initial;position:fixed;inset:0;z-index:2147483647;pointer-events:none';
        const root = box.attachShadow({ mode: 'closed' });
        const labels = found.map((el, i) => {
          const r = el.getBoundingClientRect(), label = document.createElement('span');
          label.textContent = found.length <= letters.length ? letters[i] : letters[Math.floor(i / letters.length)] + letters[i % letters.length];
          label.style.cssText = `position:fixed;left:${Math.max(0, r.left - 4)}px;top:${Math.max(0, r.top - 4)}px;background:#E5B567;color:#0C0C0D;font:bold 11px ui-monospace,monospace;padding:1px 4px;border-radius:4px;box-shadow:0 2px 6px #0008`;
          root.append(label);
          return { el, label, text: label.textContent };
        });
        document.documentElement.append(box);
        hints = { box, labels };
      }

      function pick(el) {
        end();
        if (editing(el)) return el.focus();
        el.focus({ preventScroll: true });
        el.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, view: window, metaKey: behind }));
      }

      globalThis.salttyHints = () => { end(); behind = false; start(); };

      addEventListener('keydown', e => {
        // An agent's `browser press` is for the page.
        if (!e.isTrusted || e.metaKey || e.ctrlKey || e.altKey || e.isComposing) return;
        const take = () => { e.preventDefault(); e.stopImmediatePropagation(); };
        if (hints) {
          take();
          if (e.key.length > 1) { if (e.key !== 'Shift') end(); return; }
          const next = typed + e.key.toLowerCase(), left = hints.labels.filter(h => h.text.startsWith(next));
          if (!left.length) return;
          typed = next;
          if (left.length === 1 && left[0].text === typed) return pick(left[0].el);
          for (const h of hints.labels) h.label.style.display = left.includes(h) ? '' : 'none';
          return;
        }
        if (e.key === 'Tab') {
          if (off) return;
          showRing(true);
          const next = salttyFind.beside(e.shiftKey);
          if (next) { take(); next.focus(); }
          return;
        }
        if (e.key === 'Escape') { showRing(false); if (off) { off = false; take(); } else if (editing(focused())) focused().blur(); return; }
        if (off || editing(focused())) return;
        const first = g;
        g = false;
        switch (e.key) {
          case 'j': scroll(70); break;
          case 'k': scroll(-70); break;
          case 'd': scroll(innerHeight / 2); break;
          case 'u': scroll(-innerHeight / 2); break;
          case 'g': if (first) scroll(-1e9); else g = true; break;
          case 'G': scroll(1e9); break;
          case 'H': history.back(); break;
          case 'L': history.forward(); break;
          case 'f': case 'F': behind = e.key === 'F'; start(); break;
          case '/': find(0); break;
          case 'n': case 'N': if (!salttyFind.text) return; find(e.key === 'n' ? 1 : -1); break;
          case 'i': off = true; break;
          default: return;
        }
        take();
      }, true);
      addEventListener('mousedown', () => showRing(false), true);
      addEventListener('scroll', end, true);
      addEventListener('pagehide', end);
    })();
    """#

    // The page as text: headings, visible text, and interactive elements with refs (`[e3] button "Sign in"`).
    static let snapshot = #"""
    const interactive = 'a[href],button,input:not([type=hidden]),textarea,select,summary,[role=button],[role=link],[role=checkbox],[role=tab],[role=menuitem],[role=switch],[contenteditable=true]';
    const clip = s => { s = (s || '').replace(/\s+/g, ' ').trim(); return s.length > 120 ? s.slice(0, 117) + '…' : s; };
    const visible = el => !!(el.offsetWidth || el.offsetHeight || el.getClientRects().length) && getComputedStyle(el).visibility !== 'hidden';
    const buttonish = el => el.tagName === 'INPUT' && ['submit', 'button', 'reset'].includes(el.type);
    const name = el => clip(el.getAttribute('aria-label') || (el.labels && el.labels[0] && el.labels[0].innerText)
      || el.placeholder || el.innerText || el.title || el.alt || (buttonish(el) ? el.value : ''));
    const role = el => {
      const tag = el.tagName.toLowerCase();
      if (el.getAttribute('role')) return el.getAttribute('role');
      if (tag === 'a') return 'link';
      if (tag === 'input') return { checkbox: 'checkbox', radio: 'radio', submit: 'button', button: 'button', reset: 'button' }[el.type] || 'textbox';
      if (tag === 'textarea' || el.isContentEditable) return 'textbox';
      return tag;
    };
    document.querySelectorAll('[data-saltty-ref]').forEach(e => e.removeAttribute('data-saltty-ref'));
    const out = [`${document.title} — ${location.href}`];
    let n = 0;
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, {
      acceptNode(node) {
        const el = node.nodeType === 1 ? node : node.parentElement;
        if (!el || el.closest('script,style,noscript,template,svg')) return NodeFilter.FILTER_REJECT;
        if (node.nodeType === 1 && !visible(node)) return NodeFilter.FILTER_REJECT;
        return NodeFilter.FILTER_ACCEPT;
      }
    });
    for (let node = walker.nextNode(); node && out.length < 1500; node = walker.nextNode()) {
      if (node.nodeType === 3) {
        if (node.parentElement.closest(interactive + ',h1,h2,h3,h4,h5,h6')) continue;
        const text = clip(node.textContent);
        if (text) out.push(text);
        continue;
      }
      const el = node, tag = el.tagName.toLowerCase();
      if (/^h[1-6]$/.test(tag)) { out.push('#'.repeat(+tag[1]) + ' ' + clip(el.innerText)); continue; }
      if (!el.matches(interactive)) continue;
      const ref = 'e' + (++n);
      el.setAttribute('data-saltty-ref', ref);
      const r = role(el);
      let line = `[${ref}] ${r} "${name(el)}"`;
      if (tag === 'a') line += ' -> ' + el.getAttribute('href');
      if (r === 'textbox' || r === 'select') line += ` = "${clip(el.isContentEditable ? el.innerText : el.value)}"`;
      if (el.checked) line += ' checked';
      if (el.disabled) line += ' disabled';
      out.push(line);
    }
    return out.join('\n');
    """#

    // `target` is a ref from the last snapshot (`e3`) or a CSS selector.
    private static let find = #"""
    const el = /^e\d+$/.test(target) ? document.querySelector(`[data-saltty-ref="${target}"]`) : document.querySelector(target);
    if (!el) throw new Error(`no element ${target}; take a new snapshot`);
    el.scrollIntoView({ block: 'center' });
    """#

    static let click = find + #"""
    el.focus();
    el.click();
    return 'clicked ' + target;
    """#

    // Uses the native value setter, so frameworks that track input (React and friends) see the change.
    static let fill = find + #"""
    el.focus();
    if (el.isContentEditable) {
      el.textContent = text;
    } else {
      const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype
        : el instanceof HTMLSelectElement ? HTMLSelectElement.prototype : HTMLInputElement.prototype;
      const setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
      setter ? setter.call(el, text) : (el.value = text);
    }
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
    return 'filled ' + target;
    """#

    // Injected before every page loads: pages call setPointerCapture on the synthetic pointer of `drag`, which would throw.
    static let input = #"""
    (() => {
      const capture = Element.prototype.setPointerCapture;
      Element.prototype.setPointerCapture = function (id) { try { return capture.call(this, id); } catch {} };
    })();
    """#

    // Injected before every page loads: logs fetch and XHR requests for `saltty browser network`.
    static let network = #"""
    (() => {
      const send = text => { try { window.webkit.messageHandlers.saltty.postMessage({ level: 'network', text }); } catch {} };
      const originalFetch = window.fetch;
      window.fetch = function (input, init) {
        const url = typeof input === 'string' ? input : input.url;
        const method = (init && init.method) || (input && input.method) || 'GET';
        const start = performance.now();
        const took = () => Math.round(performance.now() - start) + 'ms';
        return originalFetch.apply(this, arguments).then(
          r => { send(`${method} ${url} ${r.status} ${took()}`); return r; },
          e => { send(`${method} ${url} failed ${took()}`); throw e; });
      };
      const open = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function (method, url) {
        const start = performance.now();
        this.addEventListener('loadend', () => send(`${method} ${url} ${this.status || 'failed'} ${Math.round(performance.now() - start)}ms`));
        return open.apply(this, arguments);
      };
    })();
    """#

    // `t` is a ref from the last snapshot, a CSS selector, or `x,y` page coordinates.
    private static let pointer = #"""
    const at = (t, scroll) => {
      if (/^\d+,\d+$/.test(t)) {
        const [x, y] = t.split(',').map(Number);
        return { x, y };
      }
      const el = /^e\d+$/.test(t) ? document.querySelector(`[data-saltty-ref="${t}"]`) : document.querySelector(t);
      if (!el) throw new Error(`no element ${t}; take a new snapshot`);
      if (scroll) el.scrollIntoView({ block: 'center', behavior: 'instant' });
      const r = el.getBoundingClientRect();
      return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
    };
    const fire = (type, { x, y }, buttons) => {
      const el = document.elementFromPoint(x, y) || document.body;
      const init = { bubbles: true, cancelable: true, composed: true, view: window, clientX: x, clientY: y,
        button: 0, buttons, pointerId: 1, pointerType: 'mouse', isPrimary: true };
      el.dispatchEvent(new PointerEvent('pointer' + type, init));
      el.dispatchEvent(new MouseEvent('mouse' + type, init));
    };
    const wait = () => new Promise(r => setTimeout(r, 16));
    """#

    // Where the agent's cursor goes; the first target is scrolled to.
    static let locate = pointer + #"""
    return targets.map((t, i) => at(t, i === 0)).flatMap(p => [p.x, p.y]);
    """#

    // Presses at `from`, moves in small steps and releases at `to`, so pages that track the path see it.
    static let drag = pointer + #"""
    const a = at(from, true), b = at(to, false);
    fire('down', a, 1);
    for (let i = 1; i <= 10; i++) {
      await wait();
      fire('move', { x: a.x + (b.x - a.x) * i / 10, y: a.y + (b.y - a.y) * i / 10 }, 1);
    }
    fire('up', b, 0);
    return `dragged ${from} to ${to}`;
    """#

    static let hover = pointer + #"""
    const p = at(target, true);
    fire('over', p, 0);
    fire('move', p, 0);
    return 'hovered ' + target;
    """#

    // `key` is a KeyboardEvent key such as Enter, Escape, ArrowDown or a.
    static let press = #"""
    const el = document.activeElement || document.body;
    const init = { key, bubbles: true, cancelable: true, composed: true };
    el.dispatchEvent(new KeyboardEvent('keydown', init));
    el.dispatchEvent(new KeyboardEvent('keyup', init));
    return 'pressed ' + key;
    """#

    // Outlines the element under the mouse and waits for a click. Resolves with the element, or null
    // once `__salttyPick.cancel()` runs. The picked element stays outlined, so screenshots show it.
    static let pick = #"""
    window.__salttyPick?.cancel();
    const make = () => {
      const box = document.createElement('div');
      box.style.cssText = 'position:absolute;z-index:2147483647;pointer-events:none;border:2px solid #5B9CF2;'
        + 'background:rgba(91,156,242,.15);border-radius:3px;display:none';
      box.appendChild(document.createElement('div')).style.cssText = 'position:absolute;left:-2px;padding:1px 6px;'
        + 'border-radius:4px;white-space:nowrap;background:#2F6FD6;color:#fff;font:600 11px/16px -apple-system,sans-serif';
      return document.documentElement.appendChild(box);
    };
    // The picked element keeps its own outline while the other one follows the pointer.
    const hover = window.__salttyPick?.hover || make();
    const selected = window.__salttyPick?.selected || make();
    const show = (box, el) => {
      if (!el?.isConnected) return box.style.display = 'none';
      const r = el.getBoundingClientRect();
      Object.assign(box.style, { display: 'block', left: r.left + scrollX - 2 + 'px', top: r.top + scrollY - 2 + 'px',
        width: r.width + 4 + 'px', height: r.height + 4 + 'px' });
      const label = box.firstChild;
      label.textContent = el.tagName.toLowerCase() + (el.id ? '#' + el.id : el.classList.length ? '.' + el.classList[0] : '');
      // Above the element, or inside it at the top of the window.
      label.style.top = r.top < 22 ? '0' : '-22px';
    };
    // Keeps the picked outline on its element, also after the pointer is put down.
    const follow = window.__salttyPick?.follow || (() => {
      show(hover, null);
      show(selected, window.__salttyPick?.picked);
    });
    addEventListener('scroll', follow, true);
    addEventListener('resize', follow);
    const selectorOf = el => {
      const parts = [];
      for (let e = el; e && e !== document.documentElement; e = e.parentElement) {
        if (e.id) { parts.unshift('#' + CSS.escape(e.id)); break; }
        let part = e.tagName.toLowerCase();
        const same = [...(e.parentElement?.children || [])].filter(c => c.tagName === e.tagName);
        if (same.length > 1) part += `:nth-of-type(${same.indexOf(e) + 1})`;
        parts.unshift(part);
        if (document.querySelectorAll(parts.join(' > ')).length === 1) break;
      }
      return parts.join(' > ');
    };
    const describe = el => {
      const key = Object.keys(el).find(k => k.startsWith('__reactFiber$'));
      let component = null;
      for (let f = key && el[key]; f && !component; f = f.return) {
        if (typeof f.type === 'function') component = f.type.displayName || f.type.name || null;
      }
      const s = getComputedStyle(el);
      const styles = ['display', 'position', 'width', 'height', 'margin', 'padding', 'color', 'background-color', 'font', 'border']
        .map(p => `${p}: ${s.getPropertyValue(p)}`).join('; ');
      const html = el.outerHTML;
      return { selector: selectorOf(el), tag: html.slice(0, html.indexOf('>') + 1), component, styles,
        html: html.length > 1500 ? html.slice(0, 1500) + '…' : html };
    };
    let picked = window.__salttyPick?.picked || null;
    return await new Promise(resolve => {
      const block = e => { e.preventDefault(); e.stopPropagation(); };
      const handlers = {
        mousemove: e => {
          const el = document.elementFromPoint(e.clientX, e.clientY);
          show(hover, el === picked ? null : el);
        },
        mouseout: e => { if (!e.relatedTarget) show(hover, null); },
        pointerdown: block, mousedown: block, pointerup: block, mouseup: block,
        click: e => { block(e); picked = e.target; window.__salttyPick.picked = picked; show(hover, null); show(selected, picked); done(describe(picked)); },
      };
      for (const [type, f] of Object.entries(handlers)) addEventListener(type, f, true);
      const done = value => {
        for (const [type, f] of Object.entries(handlers)) removeEventListener(type, f, true);
        resolve(value);
      };
      window.__salttyPick = { hover, selected, picked, follow,
        unhover: () => show(hover, null),
        cancel: () => { show(hover, null); done(null); },
        stop: () => {
          done(null);
          removeEventListener('scroll', follow, true);
          removeEventListener('resize', follow);
          hover.remove();
          selected.remove();
          window.__salttyPick = null;
        } };
    });
    """#

    // Tells the pane where the page is scrolled to.
    static let scrolled = #"""
    (() => {
      const report = () => webkit.messageHandlers.saltty.postMessage({ scrollX, scrollY });
      addEventListener('scroll', report);
      addEventListener('pageshow', report);
    })();
    """#

    static let scroll = #"""
    window.scrollBy(dx, dy);
    return `scrolled to ${Math.round(scrollX)},${Math.round(scrollY)}`;
    """#
}
