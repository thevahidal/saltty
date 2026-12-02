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
}
