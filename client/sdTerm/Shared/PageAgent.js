//
//  @file        PageAgent.js
//  @description What lets a coding agent in a terminal drive the page beside it: a snapshot of the page as an indented
//               tree of roles and names with a ref on each element it can act on, and the actions on those elements —
//               click, fill, type, press, select, check, hover, scroll, wait — done the way a person's mouse and keyboard
//               would, so the page's own scripts (React, Vue, Svelte) see them as they see a person's.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-25
//
//  A script, not a module: the app evaluates it as part of an async function's body (WKWebView's callAsyncJavaScript,
//  in a WKContentWorld of its own) and then calls `globalThis.__sdtermAgent.run(command, args)`. The IIFE defines the
//  agent once per document; the content world's global lives as long as the document, so refs reset on navigation.
//
//  run(command, args) resolves to a plain JSON object with at least `text`, written for the agent to read; a failure
//  throws an Error whose message says what to do next ("take a new snapshot").
//
//  Refs ("e12") are given per element and stay the same for that element across snapshots of one document
//  (refByElement); elementByRef holds WeakRefs, so a ref never keeps a removed element alive.
//
//  Elements from same-origin frames are reached through contentDocument; `instanceof` is never used on them (each frame
//  has its own constructors), and events are made with the element's own window's constructors.
//
//  Coordinates: the pointer events carry the element's frame's viewport coordinates; the rects returned (get box, rect)
//  are CSS pixels in the top viewport, frames' offsets added.
//
//  The highlight drawn over an acted-on element is a div marked data-sdterm-overlay on the top document's root
//  element (shown as a manual popover, so it is above a modal dialog); snapshots and get text/html leave it out.
//
//  requestAnimationFrame does not run while the web view is hidden, so every wait on a frame races a timer.
//

(() => {
    'use strict';
    if (globalThis.__sdtermAgent) return;

    const VERSION = 1;
    const OVERLAY_ATTR = 'data-sdterm-overlay';
    const TEXT_MAX = 40000;           // characters of get text / get html
    const SNAPSHOT_MAX = 40000;       // characters of a snapshot unless args.maxChars says otherwise
    const NAME_MAX = 100;             // characters of an accessible name in a snapshot
    const VALUE_MAX = 200;            // characters of a field's value in a snapshot
    const LINE_MAX = 5000;            // characters of one text line in a snapshot
    const WAIT_DEFAULT = 5000;        // ms
    const WAIT_MAX = 30000;           // ms

    class AgentError extends Error {}
    const fail = (message) => { throw new AgentError(message); };

    // MARK: - Refs

    const refByElement = new WeakMap();
    const elementByRef = new Map();
    let lastRef = 0;
    let hovered = null;               // WeakRef of the element the pointer is over

    function refFor(el) {
        let ref = refByElement.get(el);
        if (!ref) {
            ref = 'e' + (++lastRef);
            refByElement.set(el, ref);
            elementByRef.set(ref, new WeakRef(el));
        }
        return ref;
    }

    function pruneRefs() {
        for (const [ref, weak] of elementByRef) if (!weak.deref()) elementByRef.delete(ref);
    }

    // MARK: - Tree helpers

    const SKIP_TAGS = new Set(['script', 'style', 'template', 'noscript', 'head', 'title', 'meta', 'link', 'base',
        'datalist', 'param', 'source', 'track']);
    const LEAF_TAGS = new Set(['input', 'textarea', 'select', 'img', 'svg', 'canvas', 'video', 'audio', 'progress',
        'meter', 'hr', 'iframe', 'frame', 'object', 'embed']);
    const TEXT_INPUTS = new Set(['text', 'search', 'url', 'tel', 'email', 'password', 'number']);
    const VALUE_INPUTS = new Set(['date', 'datetime-local', 'month', 'week', 'time', 'color', 'range']);
    const BUTTON_INPUTS = new Set(['button', 'submit', 'reset', 'image', 'file']);
    const BLOCKING_INPUTS = new Set(['text', 'search', 'url', 'tel', 'email', 'password', 'date', 'month', 'week',
        'time', 'datetime-local', 'number']);

    const clean = (s) => String(s ?? '').replace(/\s+/g, ' ').trim();
    const cut = (s, n) => (s.length > n ? s.slice(0, n - 1) + '…' : s);
    const quote = (s) => JSON.stringify(s);

    function styleOf(el) {
        const view = el.ownerDocument && el.ownerDocument.defaultView;
        return view ? view.getComputedStyle(el) : null;
    }

    // The parent in the composed tree: a shadow root's host stands for the root.
    function parentOf(node) {
        const p = node.parentNode;
        if (p && p.nodeType === 11 && p.host) return p.host;
        return p;
    }

    function parentElementOf(node) {
        const p = parentOf(node);
        return p && p.nodeType === 1 ? p : null;
    }

    function containsComposed(ancestor, node) {
        for (let n = node; n; n = parentOf(n)) if (n === ancestor) return true;
        return false;
    }

    function frameDocument(frame) {
        try {
            const doc = frame.contentDocument;
            return doc && doc.documentElement ? doc : null;
        } catch {
            return null;
        }
    }

    function childrenOf(el) {
        if (el.shadowRoot) return el.shadowRoot.childNodes;
        if (el.localName === 'slot') {
            const assigned = el.assignedNodes({ flatten: true });
            return assigned.length ? assigned : el.childNodes;
        }
        if (el.localName === 'details' && !el.open) {
            const summary = [...el.children].find((c) => c.localName === 'summary');
            return summary ? [summary] : [];
        }
        return el.childNodes;
    }

    // The document and the open shadow roots in it, and with `frames` the same-origin frames' documents.
    function rootsOf(doc, frames) {
        const roots = [];
        const visit = (root) => {
            roots.push(root);
            for (const el of root.querySelectorAll('*')) {
                if (el.shadowRoot) visit(el.shadowRoot);
                if (frames && (el.localName === 'iframe' || el.localName === 'frame')) {
                    const inner = frameDocument(el);
                    if (inner) visit(inner);
                }
            }
        };
        visit(doc);
        return roots;
    }

    function checkSelector(selector) {
        if (typeof selector !== 'string' || !selector.trim()) fail('The selector is empty.');
        try {
            document.createDocumentFragment().querySelector(selector);
        } catch {
            fail(`${quote(selector)} is not a valid CSS selector.`);
        }
    }

    // Matches in the document and its open shadow roots (as Playwright's CSS does), not in frames.
    function queryAll(selector) {
        checkSelector(selector);
        const found = [];
        for (const root of rootsOf(document, false)) found.push(...root.querySelectorAll(selector));
        return found;
    }

    function activeElementDeep() {
        let el = document.activeElement;
        for (;;) {
            if (!el) return document.body || document.documentElement;
            if (el.shadowRoot && el.shadowRoot.activeElement) { el = el.shadowRoot.activeElement; continue; }
            if (el.localName === 'iframe' || el.localName === 'frame') {
                const inner = frameDocument(el);
                if (inner && inner.activeElement && inner.activeElement !== inner.body) { el = inner.activeElement; continue; }
            }
            return el;
        }
    }

    // MARK: - Visibility

    // Connected, and every frame between it and this document still in place.
    function isAttached(el) {
        if (!el || !el.isConnected) return false;
        let view = el.ownerDocument.defaultView;
        while (view && view !== window) {
            const frame = view.frameElement;
            if (!frame || !frame.isConnected) return false;
            view = frame.ownerDocument.defaultView;
        }
        return !!view;
    }

    function hasBox(el) {
        for (const r of el.getClientRects()) if (r.width > 0 && r.height > 0) return true;
        return false;
    }

    // An inline element around blocks can report empty rects of its own; a few descendants decide then.
    function hasBoxish(el) {
        if (hasBox(el)) return true;
        let n = 0;
        for (const child of el.querySelectorAll('*')) {
            if (hasBox(child)) return true;
            if (++n > 50) break;
        }
        return false;
    }

    function shownByStyle(el) {
        if (typeof el.checkVisibility === 'function') {
            return el.checkVisibility({ visibilityProperty: true, checkVisibilityCSS: true });
        }
        for (let n = el; n; n = parentElementOf(n)) {
            const st = styleOf(n);
            if (!st || st.display === 'none') return false;
        }
        const st = styleOf(el);
        return !!st && st.visibility === 'visible';
    }

    // What an action needs: shown, with a box, inside frames that are shown.
    function isVisible(el) {
        if (!isAttached(el) || !shownByStyle(el) || !hasBoxish(el)) return false;
        let view = el.ownerDocument.defaultView;
        while (view && view !== window) {
            const frame = view.frameElement;
            if (!shownByStyle(frame) || !hasBox(frame)) return false;
            view = frame.ownerDocument.defaultView;
        }
        return true;
    }

    // MARK: - Roles

    const ROLES = new Set(['alert', 'alertdialog', 'application', 'article', 'banner', 'blockquote', 'button',
        'caption', 'cell', 'checkbox', 'code', 'columnheader', 'combobox', 'complementary', 'contentinfo',
        'definition', 'deletion', 'dialog', 'directory', 'document', 'emphasis', 'feed', 'figure', 'form', 'generic',
        'grid', 'gridcell', 'group', 'heading', 'img', 'insertion', 'link', 'list', 'listbox', 'listitem', 'log',
        'main', 'marquee', 'math', 'meter', 'menu', 'menubar', 'menuitem', 'menuitemcheckbox', 'menuitemradio',
        'navigation', 'none', 'note', 'option', 'paragraph', 'presentation', 'progressbar', 'radio', 'radiogroup',
        'region', 'row', 'rowgroup', 'rowheader', 'scrollbar', 'search', 'searchbox', 'separator', 'slider',
        'spinbutton', 'status', 'strong', 'subscript', 'superscript', 'switch', 'tab', 'table', 'tablist',
        'tabpanel', 'term', 'textbox', 'time', 'timer', 'toolbar', 'tooltip', 'tree', 'treegrid', 'treeitem']);
    const INTERACTIVE_ROLES = new Set(['button', 'link', 'textbox', 'searchbox', 'checkbox', 'radio', 'switch',
        'combobox', 'listbox', 'option', 'slider', 'spinbutton', 'menuitem', 'menuitemcheckbox', 'menuitemradio',
        'tab', 'treeitem']);
    const NAME_FROM_CONTENT = new Set(['button', 'link', 'heading', 'cell', 'gridcell', 'columnheader', 'rowheader',
        'checkbox', 'radio', 'switch', 'option', 'tab', 'menuitem', 'menuitemcheckbox', 'menuitemradio', 'treeitem',
        'tooltip']);
    // Roles named from their content that keep the name when they show children too.
    const KEEP_NAME_WITH_CHILDREN = new Set(['heading', 'link', 'button']);
    const CHECKABLE_ROLES = new Set(['checkbox', 'radio', 'switch', 'menuitemcheckbox', 'menuitemradio']);
    // Roles that say something with no name and nothing inside: the rest are left out when empty.
    const KEEP_EMPTY = new Set(['img', 'separator', 'progressbar', 'meter', 'iframe', 'cell', 'gridcell',
        'columnheader', 'rowheader', 'textbox', 'searchbox', 'combobox', 'slider', 'spinbutton']);

    function explicitRole(el) {
        const attr = el.getAttribute('role');
        if (!attr) return null;
        for (const token of attr.trim().toLowerCase().split(/\s+/)) if (ROLES.has(token)) return token;
        return null;
    }

    function hasOwnName(el) {
        return !!(clean(el.getAttribute('aria-label')) || el.getAttribute('aria-labelledby') ||
            clean(el.getAttribute('title')));
    }

    // A header or footer is the page's banner or contentinfo only outside sectioning content.
    function isScopedLandmark(el) {
        for (let n = parentElementOf(el); n; n = parentElementOf(n)) {
            if (['article', 'aside', 'main', 'nav', 'section'].includes(n.localName)) return true;
        }
        return false;
    }

    function inputRole(el) {
        const type = el.type;
        if (type === 'hidden') return 'hidden';
        if (BUTTON_INPUTS.has(type)) return 'button';
        if (type === 'checkbox') return 'checkbox';
        if (type === 'radio') return 'radio';
        if (type === 'range') return 'slider';
        if (type === 'number') return 'spinbutton';
        if (type === 'search') return el.hasAttribute('list') ? 'combobox' : 'searchbox';
        return el.hasAttribute('list') ? 'combobox' : 'textbox';
    }

    function implicitRole(el) {
        const tag = el.localName;
        switch (tag) {
            case 'a': case 'area': return el.hasAttribute('href') ? 'link' : null;
            case 'button': return 'button';
            case 'input': return inputRole(el);
            case 'select': return el.multiple || el.size > 1 ? 'listbox' : 'combobox';
            case 'textarea': return 'textbox';
            case 'h1': case 'h2': case 'h3': case 'h4': case 'h5': case 'h6': return 'heading';
            case 'nav': return 'navigation';
            case 'main': return 'main';
            case 'header': return isScopedLandmark(el) ? null : 'banner';
            case 'footer': return isScopedLandmark(el) ? null : 'contentinfo';
            case 'aside': return 'complementary';
            // A form is a landmark only when named, but which fields go together is worth saying either way.
            case 'form': return 'form';
            case 'section': return hasOwnName(el) ? 'region' : null;
            case 'search': return 'search';
            case 'article': return 'article';
            case 'ul': case 'ol': case 'menu': return 'list';
            case 'li': return 'listitem';
            case 'table': return 'table';
            case 'tr': return 'row';
            case 'td': return 'cell';
            case 'th': return el.getAttribute('scope') === 'row' ? 'rowheader' : 'columnheader';
            case 'img': return el.getAttribute('alt') === '' && !el.hasAttribute('title') ? null : 'img';
            case 'svg': return hasOwnName(el) || el.querySelector(':scope > title') ? 'img' : null;
            case 'dialog': return 'dialog';
            case 'details': return 'group';
            case 'summary': return el.parentElement && el.parentElement.localName === 'details' ? 'button' : null;
            case 'p': return 'paragraph';
            case 'blockquote': return 'blockquote';
            case 'hr': return 'separator';
            case 'progress': return 'progressbar';
            case 'meter': return 'meter';
            case 'fieldset': return 'group';
            case 'figure': return 'figure';
            case 'option': return 'option';
            case 'optgroup': return 'group';
            case 'output': return 'status';
            case 'iframe': case 'frame': return 'iframe';
            default: return null;
        }
    }

    function isEditingHost(el) {
        if (!el.isContentEditable) return false;
        const parent = parentElementOf(el);
        return !parent || !parent.isContentEditable;
    }

    function roleOf(el) {
        if (el.localName === 'input' && el.type === 'hidden') return 'hidden';
        const explicit = explicitRole(el);
        if (explicit && explicit !== 'presentation' && explicit !== 'none') return explicit;
        if (explicit && !isFocusable(el)) return null;
        if (isEditingHost(el)) return 'textbox';
        return implicitRole(el);
    }

    function isFocusable(el) {
        if (isDisabled(el)) return false;
        if (el.hasAttribute('tabindex')) return true;
        if (el.isContentEditable) return true;
        switch (el.localName) {
            case 'a': case 'area': return el.hasAttribute('href');
            case 'button': case 'select': case 'textarea': case 'iframe': return true;
            case 'input': return el.type !== 'hidden';
            case 'summary': {
                const details = el.parentElement;
                return !!details && details.localName === 'details' &&
                    [...details.children].find((c) => c.localName === 'summary') === el;
            }
            case 'audio': case 'video': return el.hasAttribute('controls');
            default: return false;
        }
    }

    function isDisabled(el) {
        try {
            if (el.matches(':disabled')) return true;
        } catch { /* not a form control */ }
        return el.getAttribute('aria-disabled') === 'true';
    }

    // MARK: - Names

    function buttonInputValue(el) {
        if (el.type === 'file') return el.files && el.files.length ? [...el.files].map((f) => f.name).join(', ') : 'Choose File';
        if (el.value) return el.value;
        if (el.type === 'submit') return 'Submit';
        if (el.type === 'reset') return 'Reset';
        return '';
    }

    function selectedLabels(select) {
        return [...select.options].filter((o) => o.selected).map((o) => clean(o.label || o.text));
    }

    // The text an element shows, as its accessible name from content takes it: alt text for images, values for
    // controls, spaces at block boundaries; hidden parts left out (the root's own hiding is not looked at).
    function textOf(root, skip) {
        const parts = [];
        const visit = (n, visible, isRoot) => {
            if (n.nodeType === 3) { if (visible) parts.push(n.data); return; }
            if (n.nodeType === 11) { for (const c of n.childNodes) visit(c, visible, false); return; }
            if (n.nodeType !== 1 || n === skip) return;
            const tag = n.localName;
            if (!isRoot && (SKIP_TAGS.has(tag) || n.hasAttribute(OVERLAY_ATTR) || n.getAttribute('aria-hidden') === 'true')) return;
            const st = styleOf(n);
            if (!isRoot && st && st.display === 'none') return;
            const shown = st ? st.visibility === 'visible' || isRoot : visible;
            if (tag === 'img' || tag === 'area' || (tag === 'input' && n.type === 'image')) {
                if (shown) parts.push(' ', n.getAttribute('alt') || '', ' ');
                return;
            }
            if (tag === 'input') {
                if (!shown) return;
                if (BUTTON_INPUTS.has(n.type)) parts.push(' ', buttonInputValue(n), ' ');
                else if (n.type !== 'checkbox' && n.type !== 'radio' && n.type !== 'password' && n.type !== 'hidden') parts.push(' ', n.value, ' ');
                return;
            }
            if (tag === 'textarea') { if (shown) parts.push(' ', n.value, ' '); return; }
            if (tag === 'select') { if (shown) parts.push(' ', selectedLabels(n).join(', '), ' '); return; }
            if (tag === 'br') { parts.push(' '); return; }
            if (tag === 'svg') {
                const title = n.querySelector(':scope > title');
                if (shown) parts.push(' ', clean(n.getAttribute('aria-label')) || (title ? title.textContent : ''), ' ');
                return;
            }
            const block = st ? !st.display.startsWith('inline') && st.display !== 'contents' : false;
            if (block) parts.push(' ');
            for (const c of childrenOf(n)) visit(c, shown, false);
            if (block) parts.push(' ');
        };
        visit(root, true, true);
        return clean(parts.join(''));
    }

    function byIdIn(el, id) {
        const root = el.getRootNode();
        return root && typeof root.getElementById === 'function' ? root.getElementById(id) : el.ownerDocument.getElementById(id);
    }

    function accessibleName(el, role) {
        const labelledBy = el.getAttribute('aria-labelledby');
        if (labelledBy) {
            const text = clean(labelledBy.split(/\s+/).map((id) => byIdIn(el, id)).filter(Boolean)
                .map((n) => textOf(n)).join(' '));
            if (text) return text;
        }
        const label = clean(el.getAttribute('aria-label'));
        if (label) return label;
        const tag = el.localName;
        if (el.labels && el.labels.length && !(tag === 'input' && el.type === 'hidden')) {
            const text = clean([...el.labels].map((l) => textOf(l, el)).join(' '));
            if (text) return text;
        }
        if (tag === 'img' || tag === 'area' || (tag === 'input' && el.type === 'image')) {
            const alt = clean(el.getAttribute('alt'));
            if (alt) return alt;
        }
        if (tag === 'input' && BUTTON_INPUTS.has(el.type) && el.type !== 'image') {
            const value = clean(buttonInputValue(el));
            if (value) return value;
        }
        if (tag === 'fieldset') {
            const legend = [...el.children].find((c) => c.localName === 'legend');
            if (legend) { const t = textOf(legend); if (t) return t; }
        }
        if (tag === 'figure') {
            const caption = [...el.children].find((c) => c.localName === 'figcaption');
            if (caption) { const t = textOf(caption); if (t) return t; }
        }
        if (tag === 'table') {
            const caption = el.caption;
            if (caption) { const t = textOf(caption); if (t) return t; }
        }
        if (tag === 'svg') {
            const title = el.querySelector(':scope > title');
            if (title) { const t = clean(title.textContent); if (t) return t; }
        }
        if (NAME_FROM_CONTENT.has(role)) {
            const text = textOf(el);
            if (text) return text;
        }
        const title = clean(el.getAttribute('title'));
        if (title) return title;
        if (tag === 'input' || tag === 'textarea') {
            const placeholder = clean(el.getAttribute('placeholder'));
            if (placeholder) return placeholder;
        }
        const ariaPlaceholder = clean(el.getAttribute('aria-placeholder'));
        if (ariaPlaceholder) return ariaPlaceholder;
        return '';
    }

    // How messages name an element: its role and name, as the snapshot shows them.
    function roleName(el) {
        let role = roleOf(el);
        if (role === 'hidden') role = 'hidden input';
        let name = role ? accessibleName(el, role) : '';
        if (!role) {
            role = el.localName === 'label' && el.control ? roleOf(el.control) : 'generic';
            name = textOf(el);
        }
        name = cut(name, 60);
        return name ? `${role} ${quote(name)}` : role;
    }

    function describe(el) {
        return `${refFor(el)} (${roleName(el)})`;
    }

    // A short CSS-like name of an element, for "covered by div.modal-backdrop".
    function shortName(el) {
        let s = el.localName;
        if (el.id) return s + '#' + el.id;
        const classes = [...el.classList].slice(0, 2);
        if (classes.length) s += '.' + classes.join('.');
        return s;
    }

    // MARK: - Values and states

    function valueOf(el, role) {
        const tag = el.localName;
        if (tag === 'input') {
            if (BUTTON_INPUTS.has(el.type) || el.type === 'checkbox' || el.type === 'radio' || el.type === 'hidden') return '';
            if (el.type === 'password') return el.value ? '•'.repeat(Math.min(el.value.length, 8)) : '';
            return el.value;
        }
        if (tag === 'textarea') return el.value;
        if (tag === 'select') return el.multiple || el.size > 1 ? '' : selectedLabels(el).join(', ');
        if (isEditingHost(el)) return el.innerText;
        if (['textbox', 'searchbox', 'combobox', 'spinbutton', 'slider'].includes(role)) {
            return el.getAttribute('aria-valuetext') || el.getAttribute('aria-valuenow') || '';
        }
        return '';
    }

    function checkedState(el) {
        if (el.localName === 'input' && (el.type === 'checkbox' || el.type === 'radio')) {
            if (el.indeterminate) return 'mixed';
            return el.checked;
        }
        const aria = el.getAttribute('aria-checked');
        if (aria === 'mixed') return 'mixed';
        return aria === 'true';
    }

    function statesOf(el, role) {
        const states = [];
        if (CHECKABLE_ROLES.has(role) || (el.localName === 'input' && (el.type === 'checkbox' || el.type === 'radio'))) {
            const checked = checkedState(el);
            if (checked === 'mixed') states.push('checked=mixed');
            else if (checked) states.push('checked');
        }
        if (isDisabled(el)) states.push('disabled');
        if (el.localName === 'summary' && el.parentElement && el.parentElement.open) states.push('expanded');
        else if (el.getAttribute('aria-expanded') === 'true') states.push('expanded');
        if (el.getAttribute('aria-selected') === 'true' || (el.localName === 'option' && el.selected)) states.push('selected');
        const pressed = el.getAttribute('aria-pressed');
        if (pressed === 'true') states.push('pressed');
        else if (pressed === 'mixed') states.push('pressed=mixed');
        if (el.required || el.getAttribute('aria-required') === 'true') states.push('required');
        return states;
    }

    function headingLevel(el) {
        const m = /^h([1-6])$/.exec(el.localName);
        if (m) return Number(m[1]);
        const level = parseInt(el.getAttribute('aria-level'), 10);
        return level > 0 ? level : 2;
    }

    // Same-origin links show their path; others the whole address.
    function linkTarget(el) {
        const href = el.getAttribute('href');
        if (href == null) return '';
        try {
            const url = new URL(href, el.ownerDocument.baseURI);
            if (url.protocol === 'javascript:') return href;
            if (url.origin === el.ownerDocument.defaultView.location.origin) return url.pathname + url.search + url.hash;
            return url.href;
        } catch {
            return href;
        }
    }

    // MARK: - Snapshot: walking the page

    // Nodes: { kind: 'role', role, name, props, ref, value, url, children, contentNamed }
    //        { kind: 'text', text, block }   — inline text merges with its inline neighbours, a block's does not
    //        { kind: 'group', children }     — a block-level wrapper that adds nothing but a boundary

    function rootContext(el) {
        const parent = el && parentElementOf(el);
        const st = parent ? styleOf(parent) : null;
        return { visible: st ? st.visibility === 'visible' : true, quiet: false, cursor: st ? st.cursor : 'auto', inRef: false };
    }

    function walkChildren(el, ctx, out) {
        for (const child of childrenOf(el)) walk(child, ctx, out);
    }

    function walk(node, ctx, out) {
        if (node.nodeType === 3) {
            if (ctx.visible && !ctx.quiet) out.push({ kind: 'text', text: node.data.replace(/\s+/g, ' '), block: false });
            return;
        }
        if (node.nodeType !== 1) return;
        const el = node;
        const tag = el.localName;
        if (SKIP_TAGS.has(tag) || el.hasAttribute(OVERLAY_ATTR) || el.getAttribute('aria-hidden') === 'true') return;
        if (el.inert) return;
        const st = styleOf(el);
        if (!st || st.display === 'none') return;
        // A fieldset's legend and a table's caption are their names already.
        if (tag === 'legend' && el.parentElement && el.parentElement.localName === 'fieldset') return;
        if (tag === 'caption') return;
        const visible = st.visibility === 'visible';
        const sub = { visible, quiet: ctx.quiet, cursor: st.cursor, inRef: ctx.inRef };
        let role = roleOf(el);
        if (role === 'hidden') return;

        if (tag === 'iframe' || tag === 'frame') {
            if (visible) out.push(frameNode(el));
            return;
        }
        if (!role && (tag === 'canvas' || tag === 'video' || tag === 'audio' || tag === 'object' || tag === 'embed' || tag === 'svg')) return;

        // A label whose control cannot be acted on stands in for it (the custom-styled checkbox), so the agent sees a
        // checkbox it can check; a label whose control is shown says nothing the control's name does not.
        let standIn = null;
        if (tag === 'label' && el.control && !role) {
            if (isVisible(el.control)) sub.quiet = true;
            else if (el.control.localName !== 'input' || el.control.type !== 'hidden') standIn = el.control;
        }

        let clickable = false;
        if (!INTERACTIVE_ROLES.has(role) && !ctx.inRef && visible) {
            clickable = el.hasAttribute('onclick') ||
                (el.hasAttribute('tabindex') && el.tabIndex >= 0) ||
                (st.cursor === 'pointer' && ctx.cursor !== 'pointer' && !(tag === 'label' && el.control && !standIn));
        }
        if (standIn && visible) clickable = true;
        const interactive = visible && (INTERACTIVE_ROLES.has(role) || clickable);
        // Nothing of a control without a box shows, and nothing of it can be acted on.
        if (interactive && !hasBoxish(el)) return;
        const ref = interactive ? refFor(el) : null;

        if (!visible) {
            walkChildren(el, sub, out);
            return;
        }
        const inline = st.display.startsWith('inline') || st.display === 'contents';
        if (!role && !ref) {
            const kids = [];
            walkChildren(el, sub, kids);
            if (inline) out.push(...kids);
            else out.push({ kind: 'group', children: kids });
            return;
        }

        const node2 = { kind: 'role', role: role || 'generic', name: '', props: [], ref, value: '', url: '', children: [], contentNamed: NAME_FROM_CONTENT.has(role) };
        if (standIn) {
            const standRole = roleOf(standIn) || 'generic';
            node2.role = standRole;
            node2.name = cut(accessibleName(standIn, standRole) || textOf(el), NAME_MAX);
            node2.contentNamed = true;
            if (role === null) role = standRole;
        } else if (role) {
            node2.name = cut(accessibleName(el, role), NAME_MAX);
        }
        if (node2.role === 'heading') node2.props.push(`level=${headingLevel(el)}`);
        if (ref) node2.props.push(`ref=${ref}`);
        node2.props.push(...statesOf(standIn || el, node2.role));
        if (node2.role === 'link' && (tag === 'a' || tag === 'area')) node2.url = linkTarget(el);
        node2.value = cut(clean(valueOf(el, role)), VALUE_MAX);

        if (tag === 'select' && (el.multiple || el.size > 1)) {
            for (const option of el.options) {
                const props = option.selected ? ['selected'] : [];
                if (option.disabled) props.push('disabled');
                node2.children.push({ kind: 'role', role: 'option', name: cut(clean(option.label || option.text), NAME_MAX), props, ref: null, value: '', url: '', children: [], contentNamed: false });
            }
        } else if (!LEAF_TAGS.has(tag) && !isEditingHost(el)) {
            sub.inRef = ctx.inRef || !!ref;
            if (standIn) sub.quiet = true;
            walkChildren(el, sub, node2.children);
        }
        out.push(node2);
    }

    function frameNode(frame) {
        const name = clean(frame.getAttribute('title') || frame.getAttribute('name'));
        const doc = frameDocument(frame);
        if (!doc) {
            return { kind: 'role', role: 'iframe', name: frame.getAttribute('src') || frame.src || name, props: [], ref: null, value: '', url: '', children: [], contentNamed: false };
        }
        const children = [];
        const body = doc.body || doc.documentElement;
        const st = styleOf(body);
        walkChildren(body, { visible: !st || st.visibility === 'visible', quiet: false, cursor: st ? st.cursor : 'auto', inRef: false }, children);
        return { kind: 'role', role: 'iframe', name, props: [], ref: null, value: '', url: '', children, contentNamed: false };
    }

    function hasRef(node) {
        return node.kind === 'role' && (!!node.ref || node.children.some(hasRef));
    }

    // Merges inline text, turns wrappers into boundaries, and drops what a node's name already says.
    function normalize(nodes) {
        const out = [];
        for (const n of nodes) {
            if (n.kind === 'text') {
                const last = out[out.length - 1];
                if (!n.block && last && last.kind === 'text' && !last.block) last.text += n.text;
                else out.push({ kind: 'text', text: n.text, block: n.block });
            } else if (n.kind === 'group') {
                const kids = normalize(n.children);
                if (!kids.length) continue;
                if (kids.every((k) => k.kind === 'text')) {
                    out.push({ kind: 'text', text: kids.map((k) => k.text).join(' '), block: true });
                } else if (kids.length > 1 && kids.some(hasRef)) {
                    // A wrapper around several things, one of them to act on, is kept: it says which Delete button
                    // belongs to which row.
                    out.push({ kind: 'role', role: 'generic', name: '', props: [], ref: null, value: '', url: '', children: kids, contentNamed: false, wrapper: true });
                } else {
                    for (const k of kids) out.push(k.kind === 'text' ? { ...k, block: true } : k);
                }
            } else {
                n.children = normalize(n.children);
                if (!n.ref && !n.name && !n.value && !n.children.length && !KEEP_EMPTY.has(n.role)) continue;
                if (n.contentNamed && n.name) {
                    if (!n.children.some(hasRef)) n.children = [];
                    else if (!KEEP_NAME_WITH_CHILDREN.has(n.role)) n.name = '';
                }
                if (n.children.length === 1 && n.children[0].kind === 'text' && n.children[0].text.trim() === n.name) n.children = [];
                out.push(n);
            }
        }
        const kept = [];
        for (const n of out) {
            if (n.kind === 'text') {
                n.text = n.text.replace(/\s+/g, ' ').trim();
                if (!n.text) continue;
            }
            kept.push(n);
        }
        return kept;
    }

    function headOf(n) {
        let line = `- ${n.role}`;
        if (n.name) line += ' ' + quote(n.name);
        for (const p of n.props) line += ` [${p}]`;
        if (n.url) line += ` -> ${n.url}`;
        return line;
    }

    function render(nodes, depth, lines) {
        const pad = '  '.repeat(depth);
        for (const n of nodes) {
            if (n.kind === 'text') { lines.push(`${pad}- text: ${cut(n.text, LINE_MAX)}`); continue; }
            const head = pad + headOf(n);
            if (n.value) { lines.push(`${head}: ${n.value}`); continue; }
            if (!n.children.length) { lines.push(head); continue; }
            if (n.children.length === 1 && n.children[0].kind === 'text') {
                lines.push(`${head}: ${cut(n.children[0].text, LINE_MAX)}`);
                continue;
            }
            lines.push(head + ':');
            render(n.children, depth + 1, lines);
        }
    }

    function textUnder(n) {
        if (n.kind === 'text') return n.text;
        return [n.name, ...n.children.map(textUnder)].filter(Boolean).join(' ');
    }

    function renderInteractive(nodes, lines) {
        for (const n of nodes) {
            if (n.kind !== 'role') continue;
            if (n.ref) {
                const flat = { ...n };
                if (!flat.name) flat.name = cut(clean(n.children.map(textUnder).join(' ')), NAME_MAX);
                lines.push(headOf(flat) + (n.value ? `: ${n.value}` : ''));
            }
            renderInteractive(n.children, lines);
        }
    }

    function snapshot(args) {
        pruneRefs();
        const roots = [];
        if (args.selector != null) {
            const found = queryAll(args.selector);
            if (!found.length) fail(`Nothing on the page matches ${quote(args.selector)}.`);
            for (const el of found) {
                const nodes = [];
                walk(el, rootContext(el), nodes);
                roots.push(...normalize(nodes));
            }
        } else {
            const body = document.body || document.documentElement;
            const nodes = [];
            if (body) walk(body, rootContext(body), nodes);
            roots.push(...normalize(nodes));
        }
        // The page's outermost wrappers say nothing about it.
        while (roots.length === 1 && roots[0].wrapper) roots.splice(0, 1, ...roots[0].children);
        const lines = [];
        if (args.interactive) renderInteractive(roots, lines);
        else render(roots, 0, lines);

        const max = Math.max(200, Number(args.maxChars) > 0 ? Number(args.maxChars) : SNAPSHOT_MAX);
        const room = 80;    // for the line that says where the snapshot was cut
        let text = '';
        for (let i = 0; i < lines.length; i++) {
            const line = lines[i];
            const last = i === lines.length - 1;
            if (text.length + line.length + 1 > (last ? max : max - room)) {
                text += `- … (cut at ${text.length} characters: use selector to look at a part)`;
                break;
            }
            text += line + '\n';
        }
        text = text.replace(/\n$/, '');
        if (!text) {
            text = args.selector != null
                ? `${quote(args.selector)} shows nothing that is visible.`
                : (args.interactive ? 'Nothing on the page can be acted on.' : 'The page shows nothing.');
        }
        return { text, title: document.title, url: location.href };
    }

    // MARK: - Targets

    function parseTarget(target) {
        if (target == null || target === '') fail('This command needs a target: { ref: "e12" }, { selector: "css" } or { text: "Sign in" }.');
        if (typeof target === 'string') {
            const ref = target.replace(/^@/, '').replace(/^ref=/, '');
            return /^e\d+$/.test(ref) ? { ref } : { selector: target };
        }
        if (typeof target !== 'object') fail('The target must be { ref }, { selector } or { text }.');
        if (target.ref != null) return { ref: String(target.ref).replace(/^@/, '').replace(/^ref=/, '') };
        if (target.selector != null) return { selector: String(target.selector) };
        if (target.text != null) return { text: String(target.text) };
        fail('The target must be { ref }, { selector } or { text }.');
    }

    function looksClickable(el) {
        if (el.hasAttribute('onclick') || (el.hasAttribute('tabindex') && el.tabIndex >= 0)) return true;
        const st = styleOf(el);
        if (!st || st.cursor !== 'pointer') return false;
        const parent = parentElementOf(el);
        const pst = parent ? styleOf(parent) : null;
        return !pst || pst.cursor !== 'pointer';
    }

    // Elements whose accessible name or text is `text`: interactive ones first, else the innermost others.
    function findByText(text) {
        const needle = clean(text).toLowerCase();
        if (!needle) fail('The text to find is empty.');
        const interactive = [];
        const others = [];
        for (const root of rootsOf(document, true)) {
            for (const el of root.querySelectorAll('*')) {
                if (SKIP_TAGS.has(el.localName) || el.hasAttribute(OVERLAY_ATTR)) continue;
                const content = clean(el.textContent).toLowerCase();
                const attrs = [el.getAttribute('aria-label'), el.getAttribute('title'), el.getAttribute('placeholder'),
                    el.getAttribute('alt'), el.localName === 'input' ? el.value : null].filter(Boolean).join(' ').toLowerCase();
                const labelled = el.labels && el.labels.length && [...el.labels].some((l) => clean(l.textContent).toLowerCase().includes(needle));
                if (!content.includes(needle) && !attrs.includes(needle) && !labelled && !el.hasAttribute('aria-labelledby')) continue;
                const role = roleOf(el);
                if (role === 'hidden') continue;
                if (INTERACTIVE_ROLES.has(role) || looksClickable(el)) {
                    const name = clean(role ? accessibleName(el, role) : '').toLowerCase();
                    if (name === needle || (content.length <= needle.length * 2 + 20 && clean(textOf(el)).toLowerCase() === needle)) {
                        interactive.push(el);
                        continue;
                    }
                }
                if (content.length <= needle.length * 2 + 20 && clean(textOf(el)).toLowerCase() === needle) others.push(el);
            }
        }
        // Of an element and its descendants that both read the text, the descendant is the one meant.
        const innermost = others.filter((el) => !others.some((o) => o !== el && containsComposed(el, o)));
        // A clickable wrapper around a button that reads the same is the button.
        const outer = interactive.filter((el) => !interactive.some((o) => o !== el && containsComposed(el, o) && INTERACTIVE_ROLES.has(roleOf(o))));
        return { interactive: outer, others: innermost };
    }

    function pickOne(found, what, needVisible) {
        const visible = found.filter(isVisible);
        if (needVisible) {
            if (visible.length === 1) return visible[0];
            if (!found.length) fail(`Nothing on the page matches ${what}.`);
            if (!visible.length) {
                fail(found.length === 1
                    ? `${describe(found[0])} is not visible.`
                    : `${what} matches ${found.length} elements, and none of them is visible.`);
            }
            fail(`${what} matches ${visible.length} elements: use a ref from a snapshot, or a more exact selector.`);
        }
        if (found.length === 1) return found[0];
        if (visible.length === 1) return visible[0];
        if (!found.length) fail(`Nothing on the page matches ${what}.`);
        fail(`${what} matches ${found.length} elements: use a ref from a snapshot, or a more exact selector.`);
    }

    // The element a target names. `visible` (the default) is what actions need.
    function resolve(target, { visible = true } = {}) {
        const t = parseTarget(target);
        if (t.ref) {
            const weak = elementByRef.get(t.ref);
            const el = weak && weak.deref();
            if (!el || !isAttached(el)) fail(`No element ${t.ref} on the page now: take a new snapshot.`);
            if (visible && !isVisible(el)) fail(`${describe(el)} is not visible.`);
            return el;
        }
        if (t.selector != null) return pickOne(queryAll(t.selector), quote(t.selector), visible);
        const { interactive, others } = findByText(t.text);
        const what = quote(t.text);
        if (interactive.length) {
            const shown = interactive.filter(isVisible);
            if (shown.length || !others.length || !visible) return pickOne(interactive, what, visible);
        }
        return pickOne(others, what, visible);
    }

    // A label stands for its control in fill, select and check.
    function controlOf(el) {
        return el.localName === 'label' && el.control ? el.control : el;
    }

    // MARK: - Highlight and frames

    function topRect(el) {
        const r = el.getBoundingClientRect();
        let x = r.left, y = r.top;
        let view = el.ownerDocument.defaultView;
        while (view && view !== window) {
            const frame = view.frameElement;
            if (!frame) break;
            const fr = frame.getBoundingClientRect();
            const fs = styleOf(frame);
            x += fr.left + frame.clientLeft + (fs ? parseFloat(fs.paddingLeft) || 0 : 0);
            y += fr.top + frame.clientTop + (fs ? parseFloat(fs.paddingTop) || 0 : 0);
            view = frame.ownerDocument.defaultView;
        }
        const round = (v) => Math.round(v * 100) / 100;
        return { x: round(x), y: round(y), width: round(r.width), height: round(r.height) };
    }

    function highlight(el) {
        try {
            const r = topRect(el);
            if (!r.width && !r.height) return;
            const div = document.createElement('div');
            div.setAttribute(OVERLAY_ATTR, '');
            const pad = 2;
            // The popover's user-agent style (inset 0, margin auto, a border, Canvas colours) is undone first.
            div.style.cssText = [
                'inset:auto', 'position:fixed', `left:${r.x - pad}px`, `top:${r.y - pad}px`,
                `width:${r.width + pad * 2}px`, `height:${r.height + pad * 2}px`,
                'margin:0', 'padding:0', 'border:0', 'overflow:visible', 'box-sizing:border-box',
                'outline:2px solid #0A84FF', 'outline-offset:0', 'border-radius:4px',
                'background:rgba(10,132,255,0.08)', 'pointer-events:none', 'z-index:2147483647', 'opacity:1',
                'transition:none', 'color:transparent',
            ].map((d) => d + ' !important').join(';');
            (document.documentElement || document.body).appendChild(div);
            // A manual popover is in the top layer, above a modal dialog and its backdrop, and closes no other popover.
            if (typeof div.showPopover === 'function') {
                div.setAttribute('popover', 'manual');
                try { div.showPopover(); } catch { /* shown in place */ }
            }
            if (typeof div.animate === 'function') {
                div.animate([{ opacity: 1 }, { opacity: 1, offset: 0.35 }, { opacity: 0 }], { duration: 700, easing: 'ease-out', fill: 'forwards' });
            }
            setTimeout(() => div.remove(), 750);
        } catch { /* a highlight is never worth failing an action */ }
    }

    // A document that is about to be replaced takes any reply still pending with it, so an action that starts a
    // navigation answers at once (beforeunload, or the Navigation API's navigate event where WebKit has it).
    let navigating = false;
    const navigationWaiters = new Set();
    function navigationStarted() {
        navigating = true;
        for (const wake of navigationWaiters) wake();
        navigationWaiters.clear();
    }
    window.addEventListener('beforeunload', navigationStarted, true);
    try {
        if (window.navigation && typeof window.navigation.addEventListener === 'function') {
            window.navigation.addEventListener('navigate', (event) => {
                if (event.destination && event.destination.sameDocument === false) navigationStarted();
            });
        }
    } catch { /* no Navigation API */ }

    // Two frames for a synchronous re-render to show; a timer, since frames stop while the view is hidden.
    function settle() {
        return new Promise((resolve) => {
            let done = false;
            const finish = () => { if (!done) { done = true; navigationWaiters.delete(finish); resolve(); } };
            if (navigating) { finish(); return; }
            navigationWaiters.add(finish);
            requestAnimationFrame(() => requestAnimationFrame(finish));
            setTimeout(finish, 100);
        });
    }

    // What an action's reply adds when the action sent the page elsewhere.
    function afterNavigation(text) {
        return navigating ? `${text} The page is loading a new document: take a snapshot once it has loaded.` : text;
    }

    const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

    function scrollIntoView(el) {
        try {
            el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
        } catch {
            el.scrollIntoView();
        }
    }

    // MARK: - Pointer

    function centerOf(el) {
        const rects = [...el.getClientRects()].filter((r) => r.width > 0 && r.height > 0);
        const r = rects[0] || el.getBoundingClientRect();
        const view = el.ownerDocument.defaultView;
        // The centre of the part inside the viewport, so a tall element is hit where it shows.
        const left = Math.max(r.left, 0), right = Math.min(r.right, view.innerWidth);
        const top = Math.max(r.top, 0), bottom = Math.min(r.bottom, view.innerHeight);
        if (right > left && bottom > top) return { x: (left + right) / 2, y: (top + bottom) / 2 };
        return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
    }

    function elementAt(doc, x, y) {
        let el = doc.elementFromPoint(x, y);
        while (el && el.shadowRoot) {
            const inner = el.shadowRoot.elementFromPoint(x, y);
            if (!inner || inner === el) break;
            el = inner;
        }
        return el;
    }

    function mouseInit(el, x, y, extra) {
        const view = el.ownerDocument.defaultView;
        return {
            bubbles: true, cancelable: true, composed: true, view,
            clientX: x, clientY: y, screenX: x + (view.screenX || 0), screenY: y + (view.screenY || 0),
            button: 0, buttons: 0, detail: 0, ...extra,
        };
    }

    function fireMouse(el, type, init) {
        const view = el.ownerDocument.defaultView;
        return el.dispatchEvent(new view.MouseEvent(type, init));
    }

    function firePointer(el, type, init) {
        const view = el.ownerDocument.defaultView;
        const Ctor = view.PointerEvent || view.MouseEvent;
        return el.dispatchEvent(new Ctor(type, { pointerId: 1, pointerType: 'mouse', isPrimary: true, width: 1, height: 1, ...init }));
    }

    function moveTo(el, x, y) {
        const previous = hovered && hovered.deref();
        if (previous === el) {
            firePointer(el, 'pointermove', mouseInit(el, x, y));
            fireMouse(el, 'mousemove', mouseInit(el, x, y));
            return;
        }
        if (previous && previous.isConnected) {
            const leave = !containsComposed(previous, el);
            firePointer(previous, 'pointerout', mouseInit(previous, x, y, { relatedTarget: el }));
            if (leave) firePointer(previous, 'pointerleave', mouseInit(previous, x, y, { bubbles: false, cancelable: false, relatedTarget: el }));
            fireMouse(previous, 'mouseout', mouseInit(previous, x, y, { relatedTarget: el }));
            if (leave) fireMouse(previous, 'mouseleave', mouseInit(previous, x, y, { bubbles: false, cancelable: false, relatedTarget: el }));
        }
        const related = previous && previous.isConnected ? previous : null;
        firePointer(el, 'pointerover', mouseInit(el, x, y, { relatedTarget: related }));
        firePointer(el, 'pointerenter', mouseInit(el, x, y, { bubbles: false, cancelable: false, relatedTarget: related }));
        fireMouse(el, 'mouseover', mouseInit(el, x, y, { relatedTarget: related }));
        fireMouse(el, 'mouseenter', mouseInit(el, x, y, { bubbles: false, cancelable: false, relatedTarget: related }));
        firePointer(el, 'pointermove', mouseInit(el, x, y));
        fireMouse(el, 'mousemove', mouseInit(el, x, y));
        hovered = new WeakRef(el);
    }

    // What a mouse press focuses: the nearest focusable element around the point, else nothing.
    function focusForPress(el) {
        for (let n = el; n; n = parentElementOf(n)) {
            if (isFocusable(n)) {
                if (n.getRootNode().activeElement !== n) n.focus({ preventScroll: true });
                return;
            }
        }
        const active = el.ownerDocument.activeElement;
        if (active && active !== el.ownerDocument.body && typeof active.blur === 'function') active.blur();
    }

    // Where the pointer goes for `el`: the element at its centre when that is inside it, else `el` itself, with what
    // covers it named. A label over its own control is not covering it.
    function aim(el) {
        scrollIntoView(el);
        const { x, y } = centerOf(el);
        const hit = elementAt(el.ownerDocument, x, y);
        if (!hit || containsComposed(el, hit)) return { at: hit || el, x, y, covered: null };
        for (let n = hit; n; n = parentElementOf(n)) {
            if (n.localName === 'label' && n.control === el) return { at: el, x, y, covered: null };
        }
        return { at: el, x, y, covered: hit };
    }

    function pressAndRelease(target, x, y, count) {
        for (let i = 1; i <= count; i++) {
            const down = firePointer(target, 'pointerdown', mouseInit(target, x, y, { buttons: 1, pressure: 0.5 }));
            // A cancelled pointerdown keeps the compatibility mouse events from being sent, as in a browser.
            let mouseDown = true;
            if (down) mouseDown = fireMouse(target, 'mousedown', mouseInit(target, x, y, { buttons: 1, detail: i }));
            if (mouseDown && i === 1) focusForPress(target);
            firePointer(target, 'pointerup', mouseInit(target, x, y, { pressure: 0 }));
            if (down) fireMouse(target, 'mouseup', mouseInit(target, x, y, { detail: i }));
            fireMouse(target, 'click', mouseInit(target, x, y, { detail: i }));
        }
        if (count === 2) fireMouse(target, 'dblclick', mouseInit(target, x, y, { detail: 2 }));
    }

    async function clickElement(el, count) {
        if (isDisabled(el)) fail(`${describe(el)} is disabled.`);
        const { at, x, y, covered } = aim(el);
        highlight(el);
        moveTo(at, x, y);
        pressAndRelease(at, x, y, count);
        await settle();
        return covered ? ` (covered by ${shortName(covered)} at its centre)` : '';
    }

    async function click(args) {
        const el = resolve(args.target);
        const name = roleName(el);
        const note = await clickElement(el, 1);
        return { text: afterNavigation(`Clicked ${name}${note}.`) };
    }

    async function dblclick(args) {
        const el = resolve(args.target);
        const name = roleName(el);
        const note = await clickElement(el, 2);
        return { text: afterNavigation(`Double-clicked ${name}${note}.`) };
    }

    async function hover(args) {
        const el = resolve(args.target);
        const { at, x, y, covered } = aim(el);
        highlight(el);
        moveTo(at, x, y);
        await settle();
        return { text: `Hovered over ${roleName(el)}${covered ? ` (covered by ${shortName(covered)} at its centre)` : ''}.` };
    }

    async function focus(args) {
        const el = resolve(args.target);
        scrollIntoView(el);
        highlight(el);
        el.focus({ preventScroll: true });
        await settle();
        const took = activeElementDeep() === el;
        return { text: took ? `Focused ${roleName(el)}.` : `${roleName(el)} did not take the focus: it may not be focusable.` };
    }

    // MARK: - Text entry

    function editableKind(el) {
        if (!el) return null;
        if (el.localName === 'input') return TEXT_INPUTS.has(el.type) && !el.readOnly && !el.disabled ? 'input' : null;
        if (el.localName === 'textarea') return !el.readOnly && !el.disabled ? 'textarea' : null;
        if (el.isContentEditable) return 'content';
        return null;
    }

    function editingHostOf(el) {
        let host = el;
        for (let n = parentElementOf(el); n && n.isContentEditable; n = parentElementOf(n)) host = n;
        return host;
    }

    // The native setter, below any the page (React's value tracker) put on the element itself.
    function setNativeValue(el, value) {
        let proto = Object.getPrototypeOf(el);
        let desc = null;
        while (proto && !(desc = Object.getOwnPropertyDescriptor(proto, 'value'))) proto = Object.getPrototypeOf(proto);
        if (desc && desc.set) desc.set.call(el, value);
        else el.value = value;
    }

    function fireInput(el, inputType, data) {
        const view = el.ownerDocument.defaultView;
        const Ctor = view.InputEvent || view.Event;
        el.dispatchEvent(new Ctor('input', { bubbles: true, composed: true, inputType, data }));
    }

    function fireChange(el) {
        el.dispatchEvent(new (el.ownerDocument.defaultView.Event)('change', { bubbles: true }));
    }

    function selectContents(el) {
        const doc = el.ownerDocument;
        const sel = doc.getSelection();
        const range = doc.createRange();
        range.selectNodeContents(el);
        sel.removeAllRanges();
        sel.addRange(range);
    }

    // Inserts at the caret as typing does; the browser's own editing first, so the page sees beforeinput and input
    // events like a person's. The fallback runs only when the browser would not edit at all.
    function insertText(el, text) {
        const kind = editableKind(el);
        if (!kind) return false;
        const doc = el.ownerDocument;
        let done = false;
        try { done = doc.execCommand('insertText', false, text); } catch { done = false; }
        if (done) return true;
        if (kind === 'content') {
            const sel = doc.getSelection();
            if (!sel.rangeCount) selectContents(el);
            const range = sel.getRangeAt(0);
            range.deleteContents();
            const node = doc.createTextNode(text);
            range.insertNode(node);
            range.setStartAfter(node);
            range.collapse(true);
            sel.removeAllRanges();
            sel.addRange(range);
        } else {
            const start = el.selectionStart, end = el.selectionEnd;
            const value = el.value;
            if (start == null) {
                setNativeValue(el, value + text);
            } else {
                setNativeValue(el, value.slice(0, start) + text + value.slice(end));
                el.setSelectionRange(start + text.length, start + text.length);
            }
        }
        fireInput(el, 'insertText', text);
        return true;
    }

    function deleteText(el, forward) {
        const kind = editableKind(el);
        if (!kind) return;
        const doc = el.ownerDocument;
        let done = false;
        try { done = doc.execCommand(forward ? 'forwardDelete' : 'delete', false, null); } catch { done = false; }
        if (done || kind === 'content') return;
        const start = el.selectionStart, end = el.selectionEnd;
        if (start == null) return;
        const value = el.value;
        let from = start, to = end;
        if (from === to) { if (forward) to = Math.min(value.length, to + 1); else from = Math.max(0, from - 1); }
        if (from === to) return;
        setNativeValue(el, value.slice(0, from) + value.slice(to));
        el.setSelectionRange(from, from);
        fireInput(el, forward ? 'deleteContentForward' : 'deleteContentBackward', null);
    }

    function selectAllIn(el) {
        const kind = editableKind(el);
        if (kind === 'input' || kind === 'textarea') el.select();
        else if (kind === 'content') selectContents(editingHostOf(el));
        else {
            const doc = el.ownerDocument;
            doc.getSelection().selectAllChildren(doc.body || doc.documentElement);
        }
    }

    function shown(text) {
        return quote(cut(text, 80));
    }

    async function fill(args) {
        if (args.text == null && args.value == null) fail('fill needs the text to put in: { target, text }.');
        const text = String(args.text ?? args.value);
        const el = controlOf(resolve(args.target));
        const tag = el.localName;
        const name = roleName(el);
        if (tag === 'select') fail(`${describe(el)} is a select: use select with the option's value or label.`);
        if (tag === 'input' && (el.type === 'checkbox' || el.type === 'radio')) fail(`${describe(el)} is a ${el.type}: use check or uncheck.`);
        if (tag === 'input' && el.type === 'file') fail(`${describe(el)} is a file picker: a page's script cannot choose files for it.`);
        const editable = tag === 'textarea' || (tag === 'input' && (TEXT_INPUTS.has(el.type) || VALUE_INPUTS.has(el.type))) || el.isContentEditable;
        if (!editable) fail(`${describe(el)} is not a field: fill takes a textbox, a textarea or an editable element.`);
        if (isDisabled(el)) fail(`${describe(el)} is disabled.`);
        if (el.readOnly) fail(`${describe(el)} is read-only.`);

        scrollIntoView(el);
        highlight(el);
        el.focus({ preventScroll: true });
        const doc = el.ownerDocument;

        if (el.isContentEditable) {
            const host = editingHostOf(el);
            selectContents(host);
            let done = false;
            try { done = text ? doc.execCommand('insertText', false, text) : doc.execCommand('delete', false, null); } catch { done = false; }
            if (!done || clean(host.innerText) !== clean(text)) {
                host.textContent = text;
                fireInput(host, 'insertReplacementText', text);
            }
            await settle();
            return { text: `Filled ${name} with ${shown(text)}.` };
        }

        if (tag === 'input' && VALUE_INPUTS.has(el.type)) {
            setNativeValue(el, text);
            fireInput(el, 'insertReplacementText', text);
            fireChange(el);
        } else {
            el.select();
            let done = false;
            try { done = text ? doc.execCommand('insertText', false, text) : doc.execCommand('delete', false, null); } catch { done = false; }
            const limited = el.maxLength >= 0 && text.length > el.maxLength && el.value === text.slice(0, el.maxLength);
            if ((!done || el.value !== text) && !limited) {
                setNativeValue(el, text);
                fireInput(el, 'insertText', text);
                fireChange(el);
            }
        }
        await settle();
        const value = el.value;
        if (value === text) return { text: `Filled ${name} with ${shown(text)}.` };
        if (el.maxLength >= 0 && value === text.slice(0, el.maxLength)) {
            return { text: `Filled ${name} with ${shown(value)}: its maxlength cut the text to ${el.maxLength} characters.` };
        }
        return { text: `Filled ${name} with ${shown(text)}; it holds ${shown(value)} now.` };
    }

    // MARK: - Keys

    const KEYS = {
        enter: { key: 'Enter', code: 'Enter', keyCode: 13, printable: true },
        tab: { key: 'Tab', code: 'Tab', keyCode: 9 },
        escape: { key: 'Escape', code: 'Escape', keyCode: 27 },
        backspace: { key: 'Backspace', code: 'Backspace', keyCode: 8 },
        delete: { key: 'Delete', code: 'Delete', keyCode: 46 },
        insert: { key: 'Insert', code: 'Insert', keyCode: 45 },
        arrowup: { key: 'ArrowUp', code: 'ArrowUp', keyCode: 38 },
        arrowdown: { key: 'ArrowDown', code: 'ArrowDown', keyCode: 40 },
        arrowleft: { key: 'ArrowLeft', code: 'ArrowLeft', keyCode: 37 },
        arrowright: { key: 'ArrowRight', code: 'ArrowRight', keyCode: 39 },
        home: { key: 'Home', code: 'Home', keyCode: 36 },
        end: { key: 'End', code: 'End', keyCode: 35 },
        pageup: { key: 'PageUp', code: 'PageUp', keyCode: 33 },
        pagedown: { key: 'PageDown', code: 'PageDown', keyCode: 34 },
        space: { key: ' ', code: 'Space', keyCode: 32, printable: true },
        shift: { key: 'Shift', code: 'ShiftLeft', keyCode: 16, location: 1 },
        control: { key: 'Control', code: 'ControlLeft', keyCode: 17, location: 1 },
        alt: { key: 'Alt', code: 'AltLeft', keyCode: 18, location: 1 },
        meta: { key: 'Meta', code: 'MetaLeft', keyCode: 91, location: 1 },
    };
    const KEY_ALIASES = { esc: 'escape', return: 'enter', up: 'arrowup', down: 'arrowdown', left: 'arrowleft',
        right: 'arrowright', del: 'delete', ' ': 'space' };
    for (let i = 1; i <= 12; i++) KEYS['f' + i] = { key: 'F' + i, code: 'F' + i, keyCode: 111 + i };

    const MODIFIERS = { shift: 'shift', control: 'ctrl', ctrl: 'ctrl', alt: 'alt', option: 'alt', meta: 'meta',
        command: 'meta', cmd: 'meta' };
    const PUNCTUATION = {
        '-': ['Minus', 189], '=': ['Equal', 187], '[': ['BracketLeft', 219], ']': ['BracketRight', 221],
        '\\': ['Backslash', 220], ';': ['Semicolon', 186], "'": ['Quote', 222], ',': ['Comma', 188],
        '.': ['Period', 190], '/': ['Slash', 191], '`': ['Backquote', 192],
        '_': ['Minus', 189, true], '+': ['Equal', 187, true], '{': ['BracketLeft', 219, true],
        '}': ['BracketRight', 221, true], '|': ['Backslash', 220, true], ':': ['Semicolon', 186, true],
        '"': ['Quote', 222, true], '<': ['Comma', 188, true], '>': ['Period', 190, true], '?': ['Slash', 191, true],
        '~': ['Backquote', 192, true], '!': ['Digit1', 49, true], '@': ['Digit2', 50, true], '#': ['Digit3', 51, true],
        '$': ['Digit4', 52, true], '%': ['Digit5', 53, true], '^': ['Digit6', 54, true], '&': ['Digit7', 55, true],
        '*': ['Digit8', 56, true], '(': ['Digit9', 57, true], ')': ['Digit0', 48, true],
    };

    const isApple = /Mac|iPhone|iPad|iPod/.test(navigator.platform || '') || /Mac OS X/.test(navigator.userAgent || '');

    // One character as a key: its code and keyCode as a US keyboard would give them, Shift when it needs it.
    function charKey(ch, shift) {
        if (/^[a-z]$/i.test(ch)) {
            const upper = ch.toUpperCase();
            const key = shift ? upper : ch;
            return { info: { key, code: 'Key' + upper, keyCode: upper.charCodeAt(0), printable: true }, shift: shift || ch !== ch.toLowerCase() };
        }
        if (/^[0-9]$/.test(ch)) return { info: { key: ch, code: 'Digit' + ch, keyCode: ch.charCodeAt(0), printable: true }, shift };
        if (ch === ' ') return { info: KEYS.space, shift };
        const p = PUNCTUATION[ch];
        if (p) return { info: { key: ch, code: p[0], keyCode: p[1], printable: true }, shift: shift || !!p[2] };
        return { info: { key: ch, code: '', keyCode: 0, printable: true }, shift };
    }

    // "Shift+Tab", "Meta+a", "Control+Enter", "+", "Shift++".
    function parseKey(spec) {
        if (typeof spec !== 'string' || !spec) fail('press needs a key, like "Enter", "Tab", "Meta+a" or "Shift+Tab".');
        const tokens = spec.split('+');
        let main = tokens.pop();
        if (main === '' && tokens.length) { tokens.pop(); main = '+'; }
        const mods = { shift: false, ctrl: false, alt: false, meta: false };
        for (const token of tokens) {
            const t = token.trim().toLowerCase();
            if (t === 'controlormeta') { mods[isApple ? 'meta' : 'ctrl'] = true; continue; }
            const m = MODIFIERS[t];
            if (!m) fail(`Unknown modifier "${token}" in "${spec}": the modifiers are Shift, Control, Alt and Meta.`);
            mods[m] = true;
        }
        if ([...main].length === 1) {
            const { info, shift } = charKey(main, mods.shift);
            mods.shift = shift;
            return { info, mods };
        }
        const name = main.toLowerCase();
        const info = KEYS[KEY_ALIASES[name] || name];
        if (!info) fail(`Unknown key "${main}": use names like Enter, Tab, Escape, Backspace, ArrowDown, PageDown, or a single character, with Shift+, Control+, Alt+ or Meta+.`);
        return { info, mods };
    }

    function keyEvent(el, type, info, mods) {
        const view = el.ownerDocument.defaultView;
        const isPress = type === 'keypress';
        const charCode = isPress ? (info.key === 'Enter' ? 13 : info.key.codePointAt(0)) : 0;
        return el.dispatchEvent(new view.KeyboardEvent(type, {
            bubbles: true, cancelable: true, composed: true, view,
            key: info.key, code: info.code, location: info.location || 0,
            keyCode: isPress ? charCode : info.keyCode, which: isPress ? charCode : info.keyCode, charCode,
            shiftKey: mods.shift, ctrlKey: mods.ctrl, altKey: mods.alt, metaKey: mods.meta, repeat: false,
        }));
    }

    function tabbables() {
        const found = [];
        const visit = (node) => {
            for (const child of childrenOf(node)) {
                if (child.nodeType !== 1) continue;
                if (SKIP_TAGS.has(child.localName) || child.hasAttribute(OVERLAY_ATTR) || child.inert) continue;
                if (isFocusable(child) && child.tabIndex >= 0 && isVisible(child)) found.push(child);
                visit(child);
            }
        };
        visit(document.body || document.documentElement);
        const positive = found.filter((el) => el.tabIndex > 0).sort((a, b) => a.tabIndex - b.tabIndex);
        return [...positive, ...found.filter((el) => el.tabIndex === 0)];
    }

    function moveFocus(from, direction) {
        const list = tabbables();
        if (!list.length) return;
        let index = list.indexOf(from);
        if (index < 0) {
            // From an element outside the order, the next one after it in the document.
            const after = list.findIndex((el) => from.compareDocumentPosition && (from.compareDocumentPosition(el) & Node.DOCUMENT_POSITION_FOLLOWING));
            index = after < 0 ? (direction > 0 ? -1 : list.length) : (direction > 0 ? after - 1 : after);
        }
        const next = list[(index + direction + list.length) % list.length];
        next.focus({ preventScroll: false });
        if (next.localName === 'input' && TEXT_INPUTS.has(next.type)) next.select();
    }

    // Enter in a field submits its form as a browser does: by its default button, or with no button when the form has
    // one field only.
    function implicitSubmit(field) {
        const form = field.form;
        if (!form) return;
        const controls = [...form.elements];
        const submitter = controls.find((c) => (c.localName === 'button' && c.type === 'submit') ||
            (c.localName === 'input' && (c.type === 'submit' || c.type === 'image')));
        if (submitter) {
            if (!isDisabled(submitter)) submitter.click();
            return;
        }
        const blocking = controls.filter((c) => c.localName === 'input' && BLOCKING_INPUTS.has(c.type));
        if (blocking.length !== 1) return;
        if (typeof form.requestSubmit === 'function') form.requestSubmit();
        else if (form.dispatchEvent(new (form.ownerDocument.defaultView.Event)('submit', { bubbles: true, cancelable: true }))) form.submit();
    }

    function isButtonLike(el) {
        if (el.localName === 'button') return true;
        if (el.localName === 'input' && BUTTON_INPUTS.has(el.type)) return true;
        return el.localName === 'summary';
    }

    function closeTopLayer(el) {
        const doc = el.ownerDocument;
        const dialogs = [...doc.querySelectorAll('dialog[open]')].filter((d) => { try { return d.matches(':modal'); } catch { return false; } });
        const dialog = dialogs[dialogs.length - 1];
        if (dialog) {
            if (typeof dialog.requestClose === 'function') dialog.requestClose();
            else if (dialog.dispatchEvent(new (doc.defaultView.Event)('cancel', { cancelable: true }))) dialog.close();
            return;
        }
        let popovers = [];
        try { popovers = [...doc.querySelectorAll(':popover-open')].filter((p) => p.getAttribute('popover') !== 'manual' && !p.hasAttribute(OVERLAY_ATTR)); } catch { /* no popovers */ }
        const last = popovers[popovers.length - 1];
        if (last) last.hidePopover();
    }

    function stepSelect(select, key) {
        const options = [...select.options];
        const enabled = options.filter((o) => !o.disabled);
        if (!enabled.length) return;
        const current = options[select.selectedIndex];
        let i = enabled.indexOf(current);
        if (key === 'Home' || key === 'PageUp') i = 0;
        else if (key === 'End' || key === 'PageDown') i = enabled.length - 1;
        else if (key === 'ArrowDown' || key === 'ArrowRight') i = Math.min(enabled.length - 1, i + 1);
        else i = Math.max(0, i - 1);
        if (enabled[i] === current) return;
        select.selectedIndex = options.indexOf(enabled[i]);
        fireInput(select, 'insertReplacementText', null);
        fireChange(select);
    }

    function stepRadio(radio, key) {
        const root = radio.form || radio.getRootNode();
        const group = [...root.querySelectorAll('input[type=radio]')].filter((r) => r.name === radio.name && !r.disabled && isVisible(r));
        if (group.length < 2) return;
        const forward = key === 'ArrowDown' || key === 'ArrowRight';
        const next = group[(group.indexOf(radio) + (forward ? 1 : -1) + group.length) % group.length];
        next.focus();
        next.click();
    }

    function moveCaret(el, key) {
        if (el.selectionStart == null) {
            if (el.type === 'number' && (key === 'ArrowUp' || key === 'ArrowDown')) {
                if (key === 'ArrowUp') el.stepUp(); else el.stepDown();
                fireInput(el, 'insertReplacementText', null);
                fireChange(el);
            }
            return;
        }
        const length = el.value.length;
        let pos;
        if (key === 'Home' || (key === 'ArrowUp' && el.localName === 'input')) pos = 0;
        else if (key === 'End' || (key === 'ArrowDown' && el.localName === 'input')) pos = length;
        else if (key === 'ArrowLeft') pos = el.selectionStart === el.selectionEnd ? Math.max(0, el.selectionStart - 1) : el.selectionStart;
        else if (key === 'ArrowRight') pos = el.selectionStart === el.selectionEnd ? Math.min(length, el.selectionEnd + 1) : el.selectionEnd;
        else return;
        el.setSelectionRange(pos, pos);
    }

    function scrollPage(el, key, mods) {
        const view = el.ownerDocument.defaultView;
        const page = view.innerHeight * 0.875;
        const by = { ArrowDown: 40, ArrowUp: -40, PageDown: page, PageUp: -page, ' ': mods.shift ? -page : page }[key];
        if (by !== undefined) view.scrollBy({ top: by, behavior: 'instant' });
        else if (key === 'Home') view.scrollTo({ top: 0, behavior: 'instant' });
        else if (key === 'End') view.scrollTo({ top: view.document.documentElement.scrollHeight, behavior: 'instant' });
    }

    function topLayerCount(doc) {
        let n = 0;
        try { n += doc.querySelectorAll('dialog:modal').length; } catch { /* no :modal */ }
        try { n += [...doc.querySelectorAll(':popover-open')].filter((p) => !p.hasAttribute(OVERLAY_ATTR)).length; } catch { /* no popovers */ }
        return n;
    }

    // What a key's default action changes, taken before the key's events so the action is skipped when the browser
    // has done it already: WebKit itself submits a form for a synthetic Enter keypress in a field and clicks a button
    // for one, and other WebKit builds may do more.
    function stateOf(el) {
        const view = el.ownerDocument.defaultView;
        let selection = null;
        try { selection = el.selectionStart == null ? null : [el.selectionStart, el.selectionEnd]; } catch { selection = null; }
        let radio = null;
        if (el.localName === 'input' && el.type === 'radio') {
            const root = el.form || el.getRootNode();
            radio = [...root.querySelectorAll('input[type=radio]')].find((r) => r.name === el.name && r.checked) || null;
        }
        return {
            active: activeElementDeep(),
            text: el.isContentEditable ? editingHostOf(el).textContent : ('value' in el ? String(el.value) : null),
            selection: selection && selection.join(','),
            index: el.localName === 'select' ? el.selectedIndex : null,
            radio,
            layers: topLayerCount(el.ownerDocument),
            scroll: `${view.scrollX},${view.scrollY}`,
        };
    }

    function textChanged(el, before) {
        const now = el.isContentEditable ? editingHostOf(el).textContent : ('value' in el ? String(el.value) : null);
        return now !== before.text;
    }

    // What the browser does for a person's key and may not do for a synthetic event, unless it did. `seen` says
    // whether a click or a submit happened during the key's events.
    function defaultAction(el, info, mods, before, seen) {
        const key = info.key;
        const kind = editableKind(el);
        const command = mods.ctrl || mods.meta;
        if (key === 'Enter') {
            if (command || mods.alt) return;
            if (kind === 'input') { if (!seen.submit && !seen.click) implicitSubmit(el); }
            else if (kind === 'textarea') { if (!textChanged(el, before)) insertLineBreak(el); }
            else if (kind === 'content') {
                if (!textChanged(el, before)) {
                    try { el.ownerDocument.execCommand(mods.shift ? 'insertLineBreak' : 'insertParagraph', false, null); } catch { /* not editable */ }
                }
            } else if ((isButtonLike(el) || (el.localName === 'a' && el.hasAttribute('href'))) && !seen.click) el.click();
            return;
        }
        if (key === 'Tab') {
            if (!command && !mods.alt && activeElementDeep() === before.active) moveFocus(el, mods.shift ? -1 : 1);
            return;
        }
        if (key === 'Escape') { if (topLayerCount(el.ownerDocument) === before.layers) closeTopLayer(el); return; }
        if (command && !mods.alt && (key === 'a' || key === 'A')) { selectAllIn(el); return; }
        if (key === 'Backspace' || key === 'Delete') { if (!textChanged(el, before)) deleteText(el, key === 'Delete'); return; }
        if (/^Arrow|^Home$|^End$|^Page/.test(key)) {
            if (el.localName === 'select') { if (el.selectedIndex === before.index) stepSelect(el, key); }
            else if (el.localName === 'input' && el.type === 'radio' && key.startsWith('Arrow')) {
                const checked = stateOf(el).radio;
                if (checked === before.radio) stepRadio(el, key);
            } else if (kind === 'input' || kind === 'textarea' || (el.localName === 'input' && el.type === 'number')) {
                if (stateOf(el).selection === before.selection && !textChanged(el, before)) moveCaret(el, key);
            } else if (!kind) {
                const view = el.ownerDocument.defaultView;
                if (`${view.scrollX},${view.scrollY}` === before.scroll) scrollPage(el, key, mods);
            }
            return;
        }
        if (!info.printable || command || mods.alt) return;
        if (key === ' ' && !kind && isSpaceActivated(el)) return;     // after keyup, as a browser does
        if (kind) { if (!textChanged(el, before)) insertText(el, key); }
        else if (key === ' ') scrollPage(el, key, mods);
    }

    function isSpaceActivated(el) {
        return isButtonLike(el) || (el.localName === 'input' && (el.type === 'checkbox' || el.type === 'radio'));
    }

    function insertLineBreak(el) {
        let done = false;
        try { done = el.ownerDocument.execCommand('insertLineBreak', false, null); } catch { done = false; }
        if (!done) insertText(el, '\n');
    }

    function fireKeyStroke(el, info, mods, withModifierKeys) {
        const held = withModifierKeys ? ['shift', 'ctrl', 'alt', 'meta'].filter((m) => mods[m]) : [];
        const modKey = { shift: KEYS.shift, ctrl: KEYS.control, alt: KEYS.alt, meta: KEYS.meta };
        const state = { shift: false, ctrl: false, alt: false, meta: false };
        // The window's capture phase comes first, so a page that stops these events still lets us see them.
        const view = el.ownerDocument.defaultView;
        const seen = { click: false, submit: false };
        const onClick = () => { seen.click = true; };
        const onSubmit = () => { seen.submit = true; };
        view.addEventListener('click', onClick, true);
        view.addEventListener('submit', onSubmit, true);
        try {
            const before = stateOf(el);
            for (const m of held) { state[m] = true; keyEvent(el, 'keydown', modKey[m], { ...state }); }
            const proceed = keyEvent(el, 'keydown', info, mods);
            let act = proceed;
            if (proceed && info.printable && !mods.ctrl && !mods.meta) act = keyEvent(el, 'keypress', info, mods);
            if (act) defaultAction(el, info, mods, before, seen);
            const after = activeElementDeep();
            const up = keyEvent(after.isConnected ? after : el, 'keyup', info, mods);
            if (act && up && info.key === ' ' && !mods.ctrl && !mods.meta && !mods.alt && !editableKind(el) && isSpaceActivated(el) && !seen.click) el.click();
            for (const m of held.reverse()) { state[m] = false; keyEvent(el, 'keyup', modKey[m], { ...state }); }
        } finally {
            view.removeEventListener('click', onClick, true);
            view.removeEventListener('submit', onSubmit, true);
        }
    }

    async function focusTarget(target) {
        const el = resolve(target);
        scrollIntoView(el);
        highlight(el);
        if (activeElementDeep() !== el) el.focus({ preventScroll: true });
        return el;
    }

    function onWhat(el) {
        if (!el || el === document.body || el === document.documentElement) return 'the page';
        return roleName(el);
    }

    async function press(args) {
        const { info, mods } = parseKey(args.key);
        const el = args.target != null ? await focusTarget(args.target) : activeElementDeep();
        const before = onWhat(el);
        fireKeyStroke(el, info, mods, true);
        await settle();
        const now = activeElementDeep();
        let text = `Pressed ${args.key} on ${before}`;
        if (now !== el) text += `; the focus is on ${onWhat(now)} now`;
        return { text: afterNavigation(text + '.') };
    }

    async function type(args) {
        if (args.text == null) fail('type needs the text to type: { text, target? }.');
        const text = String(args.text);
        const el = args.target != null ? await focusTarget(args.target) : activeElementDeep();
        const into = onWhat(el);
        const editable = !!editableKind(el);
        for (const ch of text) {
            const target = activeElementDeep();
            if (ch === '\n') { fireKeyStroke(target, KEYS.enter, { shift: false, ctrl: false, alt: false, meta: false }, false); continue; }
            if (ch === '\r') continue;
            const { info, shift } = ch === '\t' ? { info: { key: '\t', code: 'Tab', keyCode: 9, printable: true }, shift: false } : charKey(ch, false);
            fireKeyStroke(target, info, { shift, ctrl: false, alt: false, meta: false }, false);
        }
        await settle();
        if (!editable) return { text: `Typed ${shown(text)} on ${into}, which does not take text: only its key events went out.` };
        return { text: afterNavigation(`Typed ${shown(text)} into ${into}.`) };
    }

    // MARK: - Choices

    async function select(args) {
        let values = args.values ?? (args.value != null ? [args.value] : null);
        if (typeof values === 'string') values = [values];
        if (!Array.isArray(values)) fail('select needs the options to choose: { target, values: ["Medium"] }.');
        values = values.map(String);
        const el = controlOf(resolve(args.target));
        const name = roleName(el);
        if (isDisabled(el)) fail(`${describe(el)} is disabled.`);

        if (el.localName === 'select') {
            const options = [...el.options];
            const labelOf = (o) => clean(o.label || o.text);
            const list = () => options.slice(0, 50).map((o) => quote(labelOf(o)) + (o.value !== labelOf(o) ? ` (value ${quote(o.value)})` : '')).join(', ');
            const chosen = values.map((v) => {
                const lower = v.toLowerCase();
                const option = options.find((o) => o.value === v) || options.find((o) => labelOf(o) === clean(v)) ||
                    options.find((o) => o.value.toLowerCase() === lower) || options.find((o) => labelOf(o).toLowerCase() === clean(v).toLowerCase());
                if (!option) fail(`No option ${quote(v)} in ${describe(el)}. Its options: ${list() || 'none'}.`);
                if (option.disabled) fail(`Option ${quote(labelOf(option))} in ${describe(el)} is disabled.`);
                return option;
            });
            if (!el.multiple && chosen.length !== 1) fail(`${describe(el)} takes one option, not ${chosen.length}.`);
            scrollIntoView(el);
            highlight(el);
            el.focus({ preventScroll: true });
            if (el.multiple) for (const o of options) o.selected = chosen.includes(o);
            else el.selectedIndex = options.indexOf(chosen[0]);
            fireInput(el, 'insertReplacementText', null);
            fireChange(el);
            await settle();
            return { text: `Selected ${chosen.map((o) => quote(labelOf(o))).join(', ')} in ${name}.` };
        }

        if (roleOf(el) === 'listbox') {
            const options = [...el.querySelectorAll('[role=option]')];
            const chosen = values.map((v) => {
                const lower = clean(v).toLowerCase();
                const option = options.find((o) => clean(accessibleName(o, 'option')).toLowerCase() === lower) ||
                    options.find((o) => (o.getAttribute('data-value') || '').toLowerCase() === lower);
                if (!option) fail(`No option ${quote(v)} in ${describe(el)}. Its options: ${options.slice(0, 50).map((o) => quote(accessibleName(o, 'option'))).join(', ') || 'none'}.`);
                return option;
            });
            for (const option of chosen) {
                if (!isVisible(option)) scrollIntoView(option);
                await clickElement(option, 1);
            }
            return { text: afterNavigation(`Selected ${chosen.map((o) => quote(accessibleName(o, 'option'))).join(', ')} in ${name}.`) };
        }
        fail(`${describe(el)} is not a select: click it, then click the option in a new snapshot.`);
    }

    async function setChecked(args, want) {
        const picked = resolve(args.target, { visible: false });
        const el = controlOf(picked);
        const native = el.localName === 'input' && (el.type === 'checkbox' || el.type === 'radio');
        const role = roleOf(el);
        if (!native && !CHECKABLE_ROLES.has(role)) fail(`${describe(picked)} is not a checkbox, a radio button or a switch.`);
        const name = roleName(el);
        const isChecked = () => checkedState(el) === true;
        if (isChecked() === want) return { text: `${name} was already ${want ? 'checked' : 'unchecked'}.` };
        if (!want && (el.type === 'radio' || role === 'radio' || role === 'menuitemradio')) {
            fail(`${describe(el)} is a radio button: check another one of its group to uncheck it.`);
        }
        // A control hidden behind its label (a custom-styled checkbox) is checked through the label, as a person does.
        let clickable = el;
        if (!isVisible(el)) {
            const label = native && el.labels ? [...el.labels].find(isVisible) : null;
            if (picked !== el && isVisible(picked)) clickable = picked;
            else if (label) clickable = label;
            else fail(`${describe(el)} is not visible.`);
        }
        if (isDisabled(el)) fail(`${describe(el)} is disabled.`);
        const note = await clickElement(clickable, 1);
        if (isChecked() !== want) fail(`Clicked ${name}${note}, but it is still ${want ? 'unchecked' : 'checked'}: the page did not change it.`);
        return { text: afterNavigation(`${want ? 'Checked' : 'Unchecked'} ${name}${note}.`) };
    }

    // MARK: - Scroll, wait, get, rect

    async function scroll(args) {
        const dx = Number(args.dx) || 0;
        const hasDy = args.dy != null && args.dy !== '';
        if (args.target != null) {
            const el = resolve(args.target);
            if (dx || hasDy) {
                el.scrollBy({ left: dx, top: Number(args.dy) || 0, behavior: 'instant' });
                await settle();
                return { text: `Scrolled ${roleName(el)} to x=${Math.round(el.scrollLeft)}, y=${Math.round(el.scrollTop)} (it is ${el.scrollHeight} tall, ${el.clientHeight} of it shown).`, x: el.scrollLeft, y: el.scrollTop };
            }
            scrollIntoView(el);
            await settle();
            return { text: `Scrolled ${roleName(el)} into view.`, x: window.scrollX, y: window.scrollY };
        }
        const dy = hasDy ? Number(args.dy) || 0 : Math.round(window.innerHeight * 0.8);
        window.scrollBy({ left: dx, top: dy, behavior: 'instant' });
        await settle();
        const height = document.documentElement.scrollHeight;
        return {
            text: `Scrolled the page to x=${Math.round(window.scrollX)}, y=${Math.round(window.scrollY)} (it is ${height} tall, the view ${window.innerHeight}).`,
            x: window.scrollX, y: window.scrollY,
        };
    }

    function pageText() {
        const parts = [];
        for (const root of rootsOf(document, true)) {
            if (root.nodeType === 9) parts.push((root.body || root.documentElement).innerText || '');
        }
        return clean(parts.join(' ')).toLowerCase();
    }

    const seconds = (ms) => `${Math.round(ms / 100) / 10} s`;

    async function wait(args) {
        const timeout = Math.min(Math.max(Number(args.timeoutMs ?? WAIT_DEFAULT) || 0, 0), WAIT_MAX);
        const text = args.text != null && args.text !== '' ? String(args.text) : null;
        const selector = args.selector != null && args.selector !== '' ? String(args.selector) : null;
        const gone = !!args.gone;
        if (text == null && selector == null) {
            await sleep(timeout);
            return { text: `Waited ${seconds(timeout)}.` };
        }
        if (selector != null) checkSelector(selector);
        const needle = text != null ? clean(text).toLowerCase() : null;
        const textThere = () => pageText().includes(needle);
        const selectorThere = () => queryAll(selector).some(isVisible);
        const holds = () => {
            const present = [];
            if (needle != null) present.push(textThere());
            if (selector != null) present.push(selectorThere());
            return gone ? present.every((p) => !p) : present.every(Boolean);
        };
        const what = [text != null ? quote(text) : null, selector != null ? quote(selector) : null].filter(Boolean).join(' and ');
        const start = performance.now();
        const success = () => {
            const took = seconds(performance.now() - start);
            return { text: gone ? `${what} ${text != null && selector != null ? 'are' : 'is'} gone after ${took}.` : `${what} ${selector != null && text == null ? 'is visible' : 'appeared'} after ${took}.` };
        };
        const failure = () => {
            const waited = `Waited ${seconds(timeout)}`;
            if (gone) {
                if (text != null && textThere()) return `${waited}: ${quote(text)} is still on the page.`;
                return `${waited}: ${quote(selector)} still matches a visible element.`;
            }
            if (text != null && !textThere()) return `${waited}: ${quote(text)} did not appear.`;
            return `${waited}: nothing visible matches ${quote(selector)}.`;
        };
        if (holds()) return success();
        return new Promise((resolve, reject) => {
            let scheduled = false;
            let finished = false;
            const finish = (error) => {
                if (finished) return;
                finished = true;
                observer.disconnect();
                clearInterval(interval);
                clearTimeout(timer);
                navigationWaiters.delete(onNavigation);
                if (error) reject(error); else resolve(success());
            };
            const onNavigation = () => finish(new AgentError(`The page started loading a new document while waiting for ${what}: wait again once it has loaded.`));
            navigationWaiters.add(onNavigation);
            const check = () => {
                scheduled = false;
                try { if (holds()) finish(null); } catch (e) { finish(e); }
            };
            // Mutations say when to look; the interval catches what they miss (styles, frames, animations).
            const observer = new MutationObserver(() => {
                if (!scheduled) { scheduled = true; setTimeout(check, 16); }
            });
            observer.observe(document, { subtree: true, childList: true, characterData: true, attributes: true });
            const interval = setInterval(check, 100);
            const timer = setTimeout(() => {
                try { if (holds()) { finish(null); return; } } catch (e) { finish(e); return; }
                finish(new AgentError(failure()));
            }, timeout);
        });
    }

    function cutText(s, what) {
        if (s.length <= TEXT_MAX) return s;
        return s.slice(0, TEXT_MAX) + `\n… (cut at ${TEXT_MAX} characters: use a target to read ${what})`;
    }

    function outerHTMLWithoutOverlay(el) {
        if (!el.querySelector(`[${OVERLAY_ATTR}]`)) return el.outerHTML;
        const copy = el.cloneNode(true);
        for (const overlay of copy.querySelectorAll(`[${OVERLAY_ATTR}]`)) overlay.remove();
        return copy.outerHTML;
    }

    async function get(args) {
        const what = args.what;
        const target = args.target ?? (args.selector != null && what !== 'count' ? { selector: args.selector } : null);
        const el = target != null ? resolve(target, { visible: false }) : null;
        switch (what) {
            case 'text': {
                const source = el || document.body || document.documentElement;
                const value = cutText(source.innerText ?? source.textContent ?? '', 'a part');
                return { text: value, value };
            }
            case 'html': {
                const value = cutText(outerHTMLWithoutOverlay(el || document.documentElement), 'a part');
                return { text: value, value };
            }
            case 'value': {
                if (!el) fail('get value needs a target.');
                const control = controlOf(el);
                let value;
                if (control.localName === 'input' && (control.type === 'checkbox' || control.type === 'radio')) value = control.checked ? 'checked' : 'unchecked';
                else if (control.localName === 'select') value = control.multiple ? selectedLabels(control).join(', ') : control.value;
                else if (['input', 'textarea', 'output', 'option', 'progress', 'meter'].includes(control.localName)) value = String(control.value);
                else if (control.isContentEditable) value = control.innerText;
                else fail(`${describe(el)} has no value: use get text.`);
                return { text: value, value };
            }
            case 'attr': {
                if (!el) fail('get attr needs a target and the attribute\'s name.');
                if (!args.name) fail('get attr needs the attribute\'s name: { what: "attr", target, name: "href" }.');
                const value = el.getAttribute(String(args.name));
                return { text: value == null ? `${roleName(el)} has no attribute ${quote(String(args.name))}.` : value, value };
            }
            case 'count': {
                if (args.selector == null) fail('get count needs a selector.');
                const value = queryAll(String(args.selector)).length;
                return { text: `${quote(String(args.selector))} matches ${value} element${value === 1 ? '' : 's'}.`, value };
            }
            case 'box': {
                if (!el) fail('get box needs a target.');
                if (!isAttached(el) || !hasBoxish(el)) return { text: `${roleName(el)} has no box: it is not rendered.`, value: null };
                const rect = topRect(el);
                return { text: `${roleName(el)} is at x=${rect.x}, y=${rect.y}, ${rect.width}×${rect.height}.`, value: rect, rect };
            }
            case 'title': return { text: document.title, value: document.title };
            case 'url': return { text: location.href, value: location.href };
            default:
                fail(`get takes what: "text", "html", "value", "attr", "count", "box", "title" or "url", not ${quote(String(what))}.`);
        }
    }

    async function rect(args) {
        const el = resolve(args.target);
        scrollIntoView(el);
        await settle();
        const r = topRect(el);
        const name = roleName(el);
        return { text: `${name} is at x=${r.x}, y=${r.y}, ${r.width}×${r.height}.`, rect: r, name };
    }

    // MARK: - Commands

    const COMMANDS = {
        snapshot: async (args) => snapshot(args),
        click, dblclick, hover, focus, fill, type, press, select,
        check: (args) => setChecked(args, true),
        uncheck: (args) => setChecked(args, false),
        scroll, wait, get, rect,
    };

    async function run(command, args) {
        const fn = typeof command === 'string' && Object.hasOwn(COMMANDS, command) ? COMMANDS[command] : null;
        if (!fn) throw new Error(`Unknown command ${quote(String(command))}: the page takes ${Object.keys(COMMANDS).join(', ')}.`);
        // A beforeunload that led nowhere (a download, a 204) is not this command's navigation.
        navigating = false;
        try {
            return await fn(args && typeof args === 'object' ? args : {});
        } catch (e) {
            if (e instanceof AgentError) throw new Error(e.message);
            throw new Error(`${command} failed in the page: ${e && e.message ? e.message : String(e)}`);
        }
    }

    Object.defineProperty(globalThis, '__sdtermAgent', {
        value: Object.freeze({ version: VERSION, run }),
        configurable: true, enumerable: false, writable: false,
    });
})();
