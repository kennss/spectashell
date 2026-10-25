//
//  @file        PageConsole.js
//  @description What a page beside a shell writes to its console, for the agent that drives it: console.log, info,
//               warn, error and debug (and failed console.assert), uncaught errors and unhandled promise rejections,
//               each sent to the app as { level, text, source?, time } through the sdtermConsole message handler.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-25
//
//  Injected as a WKUserScript at document start in the page's own world, in the main frame and in subframes, so it sees
//  the page's console; it installs once per global (a non-enumerable flag on window).
//
//  level: 'log' | 'info' | 'warn' | 'error' | 'debug' | 'exception'. source: 'url:line:column' of the call or the
//  error, when WebKit's stack gives one. time: Date.now() in ms.
//
//  Arguments are formatted as Safari's console does, compactly: %s %d %i %f %o %O %c substitutions, strings as they
//  are, Errors as "name: message" and their first stack line, objects as JSON with cycles and depth guarded and the
//  object cut at 2000 characters. A message is cut at 10000.
//
//  Without the message handler (a test page in a browser) messages go to globalThis.__sdtermConsoleLog instead, the last
//  1000 kept. Nothing here throws into the page: every step is guarded, and the page's own console call runs first.
//
//  A page that logs in a loop would flood the app: past 500 messages in a second the rest of that second is counted,
//  not sent, and the count is sent as a warning with the next message.
//

(() => {
    'use strict';
    const FLAG = '__sdtermConsoleInstalled';
    try {
        if (window[FLAG]) return;
        Object.defineProperty(window, FLAG, { value: true, enumerable: false });
    } catch {
        return;
    }

    const OBJECT_MAX = 2000;
    const MESSAGE_MAX = 10000;
    const BUFFER_MAX = 1000;
    const PER_SECOND = 500;

    // Taken now, before the page's scripts can replace them.
    const stringify = JSON.stringify;
    const toString = Object.prototype.toString;
    const now = Date.now;
    const handler = (() => {
        try {
            const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.sdtermConsole;
            return h && typeof h.postMessage === 'function' ? h : null;
        } catch {
            return null;
        }
    })();
    let buffer = null;
    if (!handler) {
        buffer = [];
        try { Object.defineProperty(globalThis, '__sdtermConsoleLog', { value: buffer, enumerable: false }); } catch { /* kept local */ }
    }

    let windowStart = 0;
    let sentInWindow = 0;
    let dropped = 0;
    let busy = false;

    function post(message) {
        try {
            if (handler) handler.postMessage(message);
            else {
                buffer.push(message);
                if (buffer.length > BUFFER_MAX) buffer.splice(0, buffer.length - BUFFER_MAX);
            }
        } catch { /* the app is gone or the message would not serialise */ }
    }

    function send(level, text, source) {
        const time = now();
        if (time - windowStart >= 1000) {
            windowStart = time;
            sentInWindow = 0;
            if (dropped) {
                post({ level: 'warn', text: `(${dropped} console messages were not sent: the page wrote more than ${PER_SECOND} a second)`, time });
                dropped = 0;
            }
        }
        if (++sentInWindow > PER_SECOND) { dropped++; return; }
        const message = { level, text: cap(text, MESSAGE_MAX), time };
        if (source) message.source = source;
        post(message);
    }

    function cap(s, n) {
        return s.length > n ? s.slice(0, n - 1) + '…' : s;
    }

    // "fn@http://host/app.js:12:5" or "http://host/app.js:12:5" → "http://host/app.js:12:5".
    function frameSource(line) {
        if (!line) return undefined;
        const m = /(?:^|@)([^@\s]+:\d+:\d+)\s*$/.exec(line.trim());
        return m ? m[1] : undefined;
    }

    function firstStackLine(error) {
        try {
            const stack = error && error.stack;
            if (typeof stack !== 'string') return '';
            return stack.split('\n').map((l) => l.trim()).find((l) => l && l !== `${error.name}: ${error.message}`) || '';
        } catch {
            return '';
        }
    }

    function isError(value) {
        try {
            return toString.call(value) === '[object Error]' || value instanceof Error;
        } catch {
            return false;
        }
    }

    function formatError(error) {
        let head;
        try { head = `${error.name || 'Error'}: ${error.message}`; } catch { head = 'Error'; }
        const at = firstStackLine(error);
        return at ? `${head}\n    at ${at}` : head;
    }

    function formatElement(el) {
        try {
            let s = '<' + el.localName;
            if (el.id) s += ` id="${el.id}"`;
            const cls = el.getAttribute && el.getAttribute('class');
            if (cls) s += ` class="${cls}"`;
            return s + '>';
        } catch {
            return '<element>';
        }
    }

    function describeFunction(fn) {
        try { return `function ${fn.name || '(anonymous)'}()`; } catch { return 'function'; }
    }

    // JSON with the oddities JSON drops kept as text, cycles named, and a budget of keys so a huge object stops early.
    function formatObject(value) {
        const ancestors = [];
        let keys = 0;
        try {
            const json = stringify(value, function (key, v) {
                if (++keys > 2000) return '…';
                while (ancestors.length && ancestors[ancestors.length - 1] !== this) ancestors.pop();
                if (v === undefined) return 'undefined';
                if (typeof v === 'function') return describeFunction(v);
                if (typeof v === 'bigint') return `${v}n`;
                if (typeof v === 'symbol') return v.toString();
                if (typeof v === 'number' && !Number.isFinite(v)) return String(v);
                if (v === null || typeof v !== 'object') return v;
                if (ancestors.includes(v)) return '[Circular]';
                if (isError(v)) return formatError(v);
                if (typeof Node !== 'undefined' && v instanceof Node) return v.nodeType === 1 ? formatElement(v) : v.nodeName;
                if (typeof Window !== 'undefined' && v instanceof Window) return '[Window]';
                ancestors.push(v);
                if (v instanceof Map) return { Map: [...v.entries()].slice(0, 100) };
                if (v instanceof Set) return { Set: [...v.values()].slice(0, 100) };
                if (ArrayBuffer.isView(v) && !(v instanceof DataView)) return Array.from(v.slice(0, 100));
                return v;
            });
            return cap(json === undefined ? String(value) : json, OBJECT_MAX);
        } catch {
            try { return cap(String(value), OBJECT_MAX); } catch { return '[object]'; }
        }
    }

    function formatValue(value) {
        switch (typeof value) {
            case 'string': return value;
            case 'number': case 'boolean': case 'undefined': return String(value);
            case 'bigint': return `${value}n`;
            case 'symbol': return value.toString();
            case 'function': return describeFunction(value);
            default: break;
        }
        if (value === null) return 'null';
        if (isError(value)) return formatError(value);
        try {
            if (typeof Element !== 'undefined' && value instanceof Element) return formatElement(value);
        } catch { /* a cross-realm object */ }
        return formatObject(value);
    }

    function formatArgs(args) {
        let rest = args;
        let head = null;
        if (typeof args[0] === 'string' && args.length > 1 && args[0].includes('%')) {
            rest = args.slice(1);
            head = args[0].replace(/%([sdifoOc%])/g, (match, c) => {
                if (c === '%') return '%';
                if (!rest.length) return match;
                const v = rest.shift();
                try {
                    switch (c) {
                        case 's': return typeof v === 'string' ? v : formatValue(v);
                        case 'd': case 'i': return typeof v === 'symbol' ? 'NaN' : String(parseInt(v, 10));
                        case 'f': return typeof v === 'symbol' ? 'NaN' : String(parseFloat(v));
                        case 'c': return '';
                        default: return formatValue(v);
                    }
                } catch {
                    return '';
                }
            });
        }
        const parts = rest.map(formatValue);
        if (head !== null) parts.unshift(head);
        return parts.join(' ');
    }

    function report(level, args, stack) {
        if (busy) return;
        busy = true;
        try {
            // The stack was taken in the wrapper: its first line is the wrapper, its second the page's call.
            const lines = typeof stack === 'string' ? stack.split('\n') : [];
            send(level, formatArgs(args), frameSource(lines[1]));
        } catch { /* never break the page's console */ } finally {
            busy = false;
        }
    }

    const console = window.console;
    if (console) {
        for (const level of ['log', 'info', 'warn', 'error', 'debug']) {
            const original = console[level];
            if (typeof original !== 'function') continue;
            console[level] = function (...args) {
                let result;
                try { result = original.apply(this, args); } finally {
                    let stack;
                    try { stack = new Error().stack; } catch { stack = undefined; }
                    report(level, args, stack);
                }
                return result;
            };
        }
        const assert = console.assert;
        if (typeof assert === 'function') {
            console.assert = function (condition, ...args) {
                let result;
                try { result = assert.call(this, condition, ...args); } finally {
                    if (!condition) {
                        let stack;
                        try { stack = new Error().stack; } catch { stack = undefined; }
                        report('error', ['Assertion failed:', ...args], stack);
                    }
                }
                return result;
            };
        }
    }

    window.addEventListener('error', (event) => {
        try {
            // An error event that is not an ErrorEvent is a resource that failed to load; it does not reach window.
            if (!event || typeof event.message !== 'string') return;
            const text = event.message || (event.error ? formatValue(event.error) : 'Script error.');
            const at = event.error ? firstStackLine(event.error) : '';
            const source = event.filename ? `${event.filename}:${event.lineno}:${event.colno}` : frameSource(at);
            if (busy) return;
            busy = true;
            try { send('exception', at && !text.includes('\n') ? `${text}\n    at ${at}` : text, source); } finally { busy = false; }
        } catch { /* never break the page */ }
    });

    window.addEventListener('unhandledrejection', (event) => {
        try {
            if (busy) return;
            busy = true;
            try {
                const reason = event.reason;
                const source = isError(reason) ? frameSource(firstStackLine(reason)) : undefined;
                send('exception', `Unhandled promise rejection: ${formatValue(reason)}`, source);
            } finally {
                busy = false;
            }
        } catch { /* never break the page */ }
    });
})();
