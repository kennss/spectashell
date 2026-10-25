#!/usr/bin/env node
//
//  @file        run.js
//  @description The tests of the page agent (client/sdTerm/Shared/PageAgent.js) and the page console
//               (client/sdTerm/Shared/PageConsole.js), run in WebKit through Playwright against the pages in fixtures/,
//               served from two local ports (the second one is another origin, for a cross-origin frame).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-25
//
//  The agent is called the way the app calls it: its source as the body of an async function, then
//  `globalThis.__sdtermAgent.run(command, args)` (the app uses callAsyncJavaScript in a content world of its own; here it
//  runs in the page's world, which Playwright offers). The console script is added at document start in every frame,
//  as the app's WKUserScript is; with no message handler it keeps messages in globalThis.__sdtermConsoleLog.
//
//  Playwright is not a dependency of the repository: it is found as PLAYWRIGHT_CORE, a `playwright-core` or
//  `playwright` that Node resolves, or the one inside the globally installed @playwright/cli.
//
//  Usage: node scripts/page-agent-test/run.js [name-filter]   (exit status 1 when a test fails)
//

'use strict';

const assert = require('node:assert/strict');
const { execSync } = require('node:child_process');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');

const ROOT = path.resolve(__dirname, '../..');
const FIXTURES = path.join(__dirname, 'fixtures');
const AGENT = fs.readFileSync(path.join(ROOT, 'client/sdTerm/Shared/PageAgent.js'), 'utf8');
const CONSOLE = fs.readFileSync(path.join(ROOT, 'client/sdTerm/Shared/PageConsole.js'), 'utf8');

function loadPlaywright() {
    const candidates = [process.env.PLAYWRIGHT_CORE, 'playwright-core', 'playwright'].filter(Boolean);
    try {
        const globalRoot = execSync('npm root -g', { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
        candidates.push(path.join(globalRoot, '@playwright/cli/node_modules/playwright-core'));
        candidates.push(path.join(globalRoot, '@playwright/cli/node_modules/playwright'));
        candidates.push(path.join(globalRoot, 'playwright-core'), path.join(globalRoot, 'playwright'));
    } catch { /* no npm */ }
    for (const candidate of candidates) {
        try {
            const pw = require(candidate);
            if (pw.webkit) return pw;
        } catch { /* the next one */ }
    }
    throw new Error('Playwright was not found: install @playwright/cli globally, or set PLAYWRIGHT_CORE to a playwright-core folder.');
}

const TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.css': 'text/css' };

function serve() {
    return new Promise((resolve) => {
        const server = http.createServer((req, res) => {
            const url = new URL(req.url, 'http://localhost');
            const name = url.pathname === '/' ? 'index.html' : decodeURIComponent(url.pathname.slice(1));
            const file = path.join(FIXTURES, name);
            if (!file.startsWith(FIXTURES) || !fs.existsSync(file)) {
                res.writeHead(name === 'index.html' ? 200 : 404, { 'content-type': 'text/html' });
                res.end(name === 'index.html' ? '<!doctype html><title>Home</title><h1>Home page</h1>' : 'not found');
                return;
            }
            res.writeHead(200, { 'content-type': TYPES[path.extname(file)] || 'application/octet-stream' });
            fs.createReadStream(file).pipe(res);
        });
        server.listen(0, '127.0.0.1', () => resolve(server));
    });
}

class AgentFailure extends Error {}

// The app's call: the library as the body of an async function, then run(command, args).
function agentExpression(command, args) {
    return `(async function (command, args) {
if (!globalThis.__sdtermAgent) {
${AGENT}
}
return await globalThis.__sdtermAgent.run(command, args);
})(${JSON.stringify(command)}, ${JSON.stringify(args)}).then((ok) => ({ ok }), (e) => ({ error: String(e && e.message || e), isError: e instanceof Error }))`;
}

async function agent(page, command, args = {}) {
    const result = await page.evaluate(agentExpression(command, args));
    if (result.error !== undefined) throw new AgentFailure(result.error);
    return result.ok;
}

async function agentError(page, command, args = {}) {
    const result = await page.evaluate(agentExpression(command, args));
    if (result.error === undefined) throw new Error(`${command} ${JSON.stringify(args)} succeeded: ${JSON.stringify(result.ok)}`);
    assert.equal(result.isError, true, 'run rejects with an Error');
    return result.error;
}

const refOf = (snapshot, pattern) => {
    const line = snapshot.split('\n').find((l) => pattern.test(l));
    assert.ok(line, `no line matches ${pattern} in:\n${snapshot}`);
    const m = /\[ref=(e\d+)\]/.exec(line);
    assert.ok(m, `no ref in "${line}"`);
    return m[1];
};

const text = (page, selector) => page.$eval(selector, (el) => el.textContent);

// MARK: - Tests

const tests = [];
const test = (name, fn) => tests.push({ name, fn });

test('library defines the agent once and returns nothing', async ({ page, url }) => {
    await page.goto(url('form.html'));
    const first = await page.evaluate(`(async function () { if (!globalThis.__sdtermAgent) {\n${AGENT}\n} return [typeof globalThis.__sdtermAgent.run, globalThis.__sdtermAgent.version]; })()`);
    assert.deepEqual(first, ['function', 1]);
    const again = await page.evaluate(`(function () { const before = globalThis.__sdtermAgent; ${AGENT}\n; return before === globalThis.__sdtermAgent; })()`);
    assert.equal(again, true);
    const unknown = await agentError(page, 'explode');
    assert.match(unknown, /^Unknown command "explode": the page takes snapshot, click/);
});

test('snapshot of a form', async ({ page, url }) => {
    await page.goto(url('form.html'));
    const snap = await agent(page, 'snapshot');
    assert.equal(snap.title, 'Sign in');
    assert.match(snap.url, /form\.html$/);
    const t = snap.text;
    assert.match(t, /^- banner:\n {2}- img "Logo"$/m);
    assert.match(t, /^- navigation "Main":\n {2}- link "Home" \[ref=e\d+\] -> \/\n {2}- link "About" \[ref=e\d+\] -> \/about\.html$/m);
    assert.match(t, /^ {2}- heading "Welcome" \[level=1\]$/m);
    assert.match(t, /^ {2}- paragraph: Sign in to see your account\.$/m);
    assert.match(t, /- textbox "Email" \[ref=e\d+\] \[required\]$/m);
    assert.match(t, /- textbox "Password" \[ref=e\d+\]$/m);
    assert.match(t, /- checkbox "Remember me" \[ref=e\d+\]$/m);
    assert.match(t, /- combobox "Size" \[ref=e\d+\]: Medium$/m);
    assert.match(t, /- group "Plan":\n\s+- radio "Free" \[ref=e\d+\] \[checked\]\n\s+- radio "Pro" \[ref=e\d+\]$/m);
    assert.match(t, /- textbox "Notes" \[ref=e\d+\]$/m);
    assert.match(t, /- button "Disabled one" \[ref=e\d+\] \[disabled\]$/m);
    assert.match(t, /- button "Sign in" \[ref=e\d+\]$/m);
    assert.match(t, /^- contentinfo: Footer text$/m);
    // A label's text is its control's name, not a line of its own.
    assert.doesNotMatch(t, /- text: Remember me/);
    assert.doesNotMatch(t, /Plan\n.*- text: Plan/);
});

test('refs stay the same across snapshots, and a stale ref says to snapshot again', async ({ page, url }) => {
    await page.goto(url('form.html'));
    const a = await agent(page, 'snapshot');
    const b = await agent(page, 'snapshot');
    assert.equal(a.text, b.text);
    const email = refOf(a.text, /textbox "Email"/);
    await page.evaluate(() => document.getElementById('email').remove());
    const message = await agentError(page, 'click', { target: { ref: email } });
    assert.equal(message, `No element ${email} on the page now: take a new snapshot.`);
    const unknown = await agentError(page, 'click', { target: { ref: 'e999' } });
    assert.equal(unknown, 'No element e999 on the page now: take a new snapshot.');
});

test('fill, check, select and submit a form, then refs reset on the new page', async ({ page, url }) => {
    await page.goto(url('form.html'));
    const snap = (await agent(page, 'snapshot')).text;
    const r = await agent(page, 'fill', { target: { ref: refOf(snap, /textbox "Email"/) }, text: 'kennt@example.com' });
    assert.equal(r.text, 'Filled textbox "Email" with "kennt@example.com".');
    await agent(page, 'fill', { target: { selector: '#password' }, text: 'secret' });
    const checked = await agent(page, 'check', { target: { text: 'Remember me' } });
    assert.equal(checked.text, 'Checked checkbox "Remember me".');
    const again = await agent(page, 'check', { target: { text: 'Remember me' } });
    assert.equal(again.text, 'checkbox "Remember me" was already checked.');
    const sel = await agent(page, 'select', { target: { ref: refOf(snap, /combobox "Size"/) }, values: ['large'] });
    assert.equal(sel.text, 'Selected "Large" in combobox "Size".');
    await agent(page, 'select', { target: { selector: '#size' }, values: ['s'] });
    assert.equal(await page.$eval('#size', (el) => el.value), 's');
    const noOption = await agentError(page, 'select', { target: { selector: '#size' }, values: ['Huge'] });
    assert.match(noOption, /^No option "Huge" in e\d+ \(combobox "Size"\)\. Its options: "Small" \(value "s"\), "Medium" \(value "m"\)/);
    const disabled = await agentError(page, 'select', { target: { selector: '#size' }, values: ['xl'] });
    assert.match(disabled, /Option "Extra large" in .* is disabled\./);
    const fillSelect = await agentError(page, 'fill', { target: { selector: '#size' }, text: 'x' });
    assert.match(fillSelect, /is a select: use select/);
    await agent(page, 'check', { target: { text: 'Pro' } });
    assert.equal(await page.$eval('input[value=pro]', (el) => el.checked), true);
    const uncheckRadio = await agentError(page, 'uncheck', { target: { text: 'Pro' } });
    assert.match(uncheckRadio, /is a radio button: check another one/);
    await agent(page, 'fill', { target: { text: 'Notes' }, text: 'Line' });
    const snap2 = (await agent(page, 'snapshot')).text;
    assert.match(snap2, /- textbox "Email" \[ref=e\d+\] \[required\]: kennt@example\.com/);
    assert.match(snap2, /- textbox "Password" \[ref=e\d+\]: ••••••/);
    assert.match(snap2, /- checkbox "Remember me" \[ref=e\d+\] \[checked\]/);
    assert.match(snap2, /- combobox "Size" \[ref=e\d+\]: Small/);
    const disabledClick = await agentError(page, 'click', { target: { text: 'Disabled one' } });
    assert.match(disabledClick, /^e\d+ \(button "Disabled one"\) is disabled\.$/);

    const submit = refOf(snap2, /button "Sign in"/);
    await Promise.all([page.waitForURL(/result\.html/), agent(page, 'click', { target: { ref: submit } })]);
    assert.match(await text(page, '#query'), /email=kennt%40example\.com/);
    assert.match(await text(page, '#query'), /remember=on/);
    assert.match(await text(page, '#query'), /plan=pro/);
    const stale = await agentError(page, 'click', { target: { ref: submit } });
    assert.equal(stale, `No element ${submit} on the page now: take a new snapshot.`);
});

test('a React-style controlled input keeps what fill and type put in', async ({ page, url }) => {
    await page.goto(url('react.html'));
    // The fixture loses a plain assignment, as React does.
    await page.evaluate(() => { const el = document.getElementById('name'); el.value = 'naive'; el.dispatchEvent(new Event('input', { bubbles: true })); });
    assert.equal(await text(page, '#state'), 'state=');
    await agent(page, 'fill', { target: { text: 'Name' }, text: 'Kennt' });
    assert.equal(await text(page, '#state'), 'state=Kennt');
    await agent(page, 'type', { text: ' Kim' });
    assert.equal(await text(page, '#state'), 'state=Kennt Kim');
    await agent(page, 'press', { key: 'Backspace' });
    assert.equal(await text(page, '#state'), 'state=Kennt Ki');
    await agent(page, 'fill', { target: { text: 'Name' }, text: '' });
    assert.equal(await text(page, '#state'), 'state=');
    // Where the browser's editing does nothing, the native setter and an input event still reach the page.
    await page.evaluate(() => { document.execCommand = () => false; });
    await agent(page, 'fill', { target: { text: 'Name' }, text: 'Fallback' });
    assert.equal(await text(page, '#state'), 'state=Fallback');
    await agent(page, 'type', { text: '!' });
    assert.equal(await text(page, '#state'), 'state=Fallback!');
});

test('links: snapshot targets, clicks that navigate, a clickable div', async ({ page, url }) => {
    await page.goto(url('links.html'));
    const snap = (await agent(page, 'snapshot')).text;
    assert.match(snap, /^- paragraph:\n {2}- text: Read the\n {2}- link "About" \[ref=e\d+\] -> \/about\.html\n {2}- text: page, or\n {2}- link "elsewhere" \[ref=e\d+\] -> https:\/\/example\.com\/x\n {2}- text: \.$/m);
    assert.match(snap, /- link "Wrapped link" \[ref=e\d+\] -> \/about\.html#wrapped/);
    assert.match(snap, /- generic \[ref=e\d+\]: Clickable div/);
    await agent(page, 'click', { target: { text: 'Clickable div' } });
    assert.equal(await text(page, '#js'), 'Clicked div');
    // A click lands on the span inside the link; the link still navigates.
    await Promise.all([page.waitForURL(/about\.html#wrapped/), agent(page, 'click', { target: { ref: refOf(snap, /Wrapped link/) } })]);
    await page.goto(url('links.html'));
    await agent(page, 'snapshot');
    const r = await Promise.all([page.waitForURL(/about\.html$/), agent(page, 'click', { target: { text: 'About' } })]);
    assert.equal(r[1].text, 'Clicked link "About". The page is loading a new document: take a snapshot once it has loaded.');
    // Enter on a focused link follows it.
    await page.goto(url('links.html'));
    await Promise.all([page.waitForURL(/about\.html$/), agent(page, 'press', { key: 'Enter', target: { text: 'About' } })]);
});

test('todo app: add, check, delete', async ({ page, url }) => {
    await page.goto(url('todo.html'));
    await agent(page, 'fill', { target: { text: 'New todo' }, text: 'Buy milk' });
    await agent(page, 'press', { key: 'Enter' });
    await agent(page, 'fill', { target: { selector: '#new' }, text: 'Walk dog' });
    await agent(page, 'click', { target: { text: 'Add' } });
    let snap = (await agent(page, 'snapshot')).text;
    assert.match(snap, /- list:\n {2}- listitem:\n {4}- checkbox "Buy milk" \[ref=e\d+\]\n {4}- button "Delete Buy milk" \[ref=e\d+\]\n {2}- listitem:\n {4}- checkbox "Walk dog" \[ref=e\d+\]/);
    assert.match(snap, /- paragraph: 2 left/);
    await agent(page, 'check', { target: { ref: refOf(snap, /checkbox "Buy milk"/) } });
    snap = (await agent(page, 'snapshot')).text;
    assert.match(snap, /- checkbox "Buy milk" \[ref=e\d+\] \[checked\]/);
    assert.match(snap, /- paragraph: 1 left/);
    await agent(page, 'click', { target: { text: 'Delete Walk dog' } });
    snap = (await agent(page, 'snapshot')).text;
    assert.doesNotMatch(snap, /Walk dog/);
    assert.match(snap, /- paragraph: 0 left/);
    await agent(page, 'uncheck', { target: { text: 'Buy milk' } });
    assert.equal(await text(page, '#left'), '1 left');
    // Enter and the Add button each submitted the form once: WebKit's own Enter default is not done twice.
    assert.equal(await page.$eval('body', (el) => el.dataset.submits), '2');
    assert.equal(await page.$$eval('#list li', (els) => els.length), 1);
});

test('shadow DOM: snapshot, click and fill inside an open shadow root', async ({ page, url }) => {
    await page.goto(url('shadow.html'));
    const snap = (await agent(page, 'snapshot')).text;
    assert.match(snap, /- heading "Card title" \[level=2\]/);
    assert.match(snap, /- textbox "Query" \[ref=e\d+\]/);
    assert.match(snap, /- button "Shadow button" \[ref=e\d+\]/);
    assert.match(snap, /- text: Slotted text/);
    assert.match(snap, /- button "Light button" \[ref=e\d+\]/);
    await agent(page, 'fill', { target: { ref: refOf(snap, /textbox "Query"/) }, text: 'deep' });
    await agent(page, 'click', { target: { text: 'Shadow button' } });
    assert.equal(await text(page, '#out'), 'shadow clicked deep');
    await agent(page, 'click', { target: { selector: '#sb' } });
    assert.equal(await text(page, '#out'), 'shadow clicked deep');
    await agent(page, 'click', { target: { ref: refOf(snap, /Light button/) } });
    assert.equal(await text(page, '#out'), 'light clicked');
    const count = await agent(page, 'get', { what: 'count', selector: 'button' });
    assert.equal(count.value, 2);
});

test('frames: same-origin content is walked and acted on, cross-origin is named', async ({ page, url, otherUrl }) => {
    await page.goto(url('frames.html') + '?cross=' + encodeURIComponent(otherUrl('frame-inner.html')));
    await page.waitForFunction(() => document.querySelectorAll('iframe').length === 2 && document.getElementById('same').contentDocument?.getElementById('inner'));
    await page.frames()[2]?.waitForLoadState();
    const snap = (await agent(page, 'snapshot')).text;
    assert.match(snap, /- iframe "Inner":\n {2}- button "Inner button" \[ref=e\d+\]\n {2}- textbox "Inner field" \[ref=e\d+\]\n {2}- paragraph: idle/);
    assert.match(snap, new RegExp(`- iframe "${otherUrl('frame-inner.html').replace(/[.?/]/g, '\\$&')}"$`, 'm'));
    const button = refOf(snap, /Inner button/);
    await agent(page, 'click', { target: { ref: button } });
    const inner = await (await page.$('#same')).contentFrame();
    assert.equal(await inner.$eval('#innerOut', (el) => el.textContent), 'inner clicked');
    await agent(page, 'fill', { target: { text: 'Inner field' }, text: 'in a frame' });
    assert.equal(await inner.$eval('#innerInput', (el) => el.value), 'in a frame');
    // The rect is in the top viewport: the frame's offset (30, 60) and border (5) added to the button's (10, 10).
    const rect = await agent(page, 'rect', { target: { ref: button } });
    assert.deepEqual(rect.rect, { x: 45, y: 75, width: 100, height: 30 });
    assert.equal(rect.name, 'button "Inner button"');
});

test('hidden elements are left out and cannot be acted on', async ({ page, url }) => {
    await page.goto(url('hidden.html'));
    const snap = (await agent(page, 'snapshot')).text;
    for (const gone of ['Gone button', 'Invisible button', 'Zero button', 'Aria hidden button', 'Inside details']) {
        assert.doesNotMatch(snap, new RegExp(gone), `${gone} shows in:\n${snap}`);
    }
    assert.match(snap, /- group:\n {2}- button "More" \[ref=e\d+\]/);
    assert.match(snap, /- button "Shown button" \[ref=e\d+\]/);
    // A checkbox hidden behind its styled label is shown, and checked, through the label.
    assert.match(snap, /- checkbox "Fancy option" \[ref=e\d+\]/);
    await agent(page, 'check', { target: { ref: refOf(snap, /checkbox "Fancy option"/) } });
    assert.equal(await page.$eval('#fancy', (el) => el.checked), true);
    assert.match((await agent(page, 'snapshot')).text, /- checkbox "Fancy option" \[ref=e\d+\] \[checked\]/);

    assert.match(await agentError(page, 'click', { target: { selector: '#none' } }), /^e\d+ \(button "Gone button"\) is not visible\.$/);
    assert.match(await agentError(page, 'click', { target: { selector: '#vis' } }), /^e\d+ \(button "Invisible button"\) is not visible\.$/);
    assert.match(await agentError(page, 'click', { target: { selector: '#zero' } }), /^e\d+ \(button "Zero button"\) is not visible\.$/);
    assert.match(await agentError(page, 'click', { target: { text: 'Inside details' } }), /is not visible\.$/);
    assert.equal(await agentError(page, 'click', { target: { selector: '.nothing' } }), 'Nothing on the page matches ".nothing".');
    assert.equal(await agentError(page, 'click', { target: { selector: '.dup' } }), '".dup" matches 2 elements: use a ref from a snapshot, or a more exact selector.');
    assert.equal(await agentError(page, 'click', { target: { text: 'Same' } }), '"Same" matches 2 elements: use a ref from a snapshot, or a more exact selector.');
    assert.equal(await agentError(page, 'click', { target: { text: 'No such words' } }), 'Nothing on the page matches "No such words".');
    assert.equal(await agentError(page, 'click', { target: { selector: 'button[' } }), '"button[" is not a valid CSS selector.');
    assert.match(await agentError(page, 'click', {}), /^This command needs a target/);
    // Opening the details shows what is inside.
    await agent(page, 'click', { target: { text: 'More' } });
    assert.match((await agent(page, 'snapshot')).text, /- button "More" \[ref=e\d+\] \[expanded\]\n {2}- button "Inside details" \[ref=e\d+\]/);
});

test('a covered element is still clicked, and the cover is named', async ({ page, url }) => {
    await page.goto(url('covered.html'));
    const r = await agent(page, 'click', { target: { text: 'Save' } });
    assert.equal(r.text, 'Clicked button "Save" (covered by div.modal-backdrop at its centre).');
    assert.equal(await text(page, '#count'), '1');
});

test('contenteditable: fill, type, select all and delete', async ({ page, url }) => {
    await page.goto(url('editable.html'));
    const snap = (await agent(page, 'snapshot')).text;
    assert.match(snap, /- textbox "Editor" \[ref=e\d+\]: Old text/);
    await agent(page, 'fill', { target: { text: 'Editor' }, text: 'New text' });
    assert.equal(await page.$eval('#editor', (el) => el.innerText.trim()), 'New text');
    assert.equal(await text(page, '#mirror'), 'mirror:New text');
    await agent(page, 'type', { text: ' more' });
    assert.equal(await page.$eval('#editor', (el) => el.innerText.trim()), 'New text more');
    await agent(page, 'press', { key: 'Backspace' });
    assert.equal(await page.$eval('#editor', (el) => el.innerText.trim()), 'New text mor');
    await agent(page, 'press', { key: 'Meta+a' });
    await agent(page, 'press', { key: 'Delete' });
    assert.equal(await page.$eval('#editor', (el) => el.innerText.trim()), '');
});

test('wait: text that appears, a selector that goes, timeouts', async ({ page, url }) => {
    await page.goto(url('wait.html'));
    const appeared = await agent(page, 'wait', { text: 'saved' });
    assert.match(appeared.text, /^"saved" appeared after \d+(\.\d)? s\.$/);
    const gone = await agent(page, 'wait', { selector: '.spinner', gone: true });
    assert.match(gone.text, /^"\.spinner" is gone after/);
    assert.equal(await agentError(page, 'wait', { text: 'Never', timeoutMs: 300 }), 'Waited 0.3 s: "Never" did not appear.');
    assert.equal(await agentError(page, 'wait', { text: 'Saved', gone: true, timeoutMs: 200 }), 'Waited 0.2 s: "Saved" is still on the page.');
    assert.equal(await agentError(page, 'wait', { selector: '#nope', timeoutMs: 200 }), 'Waited 0.2 s: nothing visible matches "#nope".');
    const slept = await agent(page, 'wait', { timeoutMs: 100 });
    assert.equal(slept.text, 'Waited 0.1 s.');
    // A wait the page leaves answers before its document goes.
    await page.evaluate(() => setTimeout(() => { location.href = 'about.html'; }, 100));
    assert.equal(await agentError(page, 'wait', { text: 'About us', timeoutMs: 5000 }),
        'The page started loading a new document while waiting for "About us": wait again once it has loaded.');
    await page.waitForURL(/about\.html$/);
    assert.match((await agent(page, 'wait', { text: 'About us' })).text, /^"About us" appeared after 0 s\.$/);
});

test('keys: Tab order, Enter submits, Space checks, arrows in a select, Escape closes a dialog', async ({ page, url }) => {
    await page.goto(url('keys.html'));
    await agent(page, 'focus', { target: { text: 'First' } });
    const tab = await agent(page, 'press', { key: 'Tab' });
    assert.equal(tab.text, 'Pressed Tab on textbox "First"; the focus is on textbox "Second" now.');
    await agent(page, 'press', { key: 'Tab' });
    await agent(page, 'press', { key: 'Enter' });
    assert.equal(await text(page, '#third'), 'Third clicked');
    await agent(page, 'press', { key: 'Space' });
    assert.equal(await page.$eval('#third', (el) => el.dataset.clicks), '2', 'Enter and Space click a button once each');
    await agent(page, 'press', { key: 'Tab' });
    await agent(page, 'press', { key: 'Space' });
    assert.equal(await page.$eval('#box', (el) => el.checked), true);
    const back = await agent(page, 'press', { key: 'Shift+Tab' });
    assert.match(back.text, /focus is on button "Third clicked" now/);
    await agent(page, 'press', { key: 'ArrowDown', target: { text: 'Color' } });
    assert.equal(await page.$eval('#color', (el) => el.value), 'Green');
    await agent(page, 'type', { text: 'a\nb', target: { text: 'Area' } });
    assert.equal(await page.$eval('#area', (el) => el.value), 'a\nb');
    await agent(page, 'press', { key: 'Control+Enter' });
    assert.match(await text(page, '#keylog'), /Control:ControlLeft:17:C Enter:Enter:13:C/);
    assert.match(await text(page, '#keylog'), /a:KeyA:65:/);
    await agent(page, 'click', { target: { text: 'Open dialog' } });
    assert.equal(await page.$eval('#dlg', (el) => el.open), true);
    assert.match((await agent(page, 'snapshot')).text, /- dialog:\n {2}- paragraph: In dialog\n {2}- button "OK" \[ref=e\d+\]/);
    await agent(page, 'press', { key: 'Escape' });
    assert.equal(await page.$eval('#dlg', (el) => el.open), false);
    assert.match(await agentError(page, 'press', { key: 'Hyper+x' }), /^Unknown modifier "Hyper"/);
    assert.match(await agentError(page, 'press', { key: 'Banana' }), /^Unknown key "Banana"/);
    await agent(page, 'type', { text: 'Hello', target: { text: 'Search' } });
    await agent(page, 'press', { key: 'Shift+A' });
    assert.equal(await page.$eval('#q', (el) => el.value), 'HelloA');
    await Promise.all([page.waitForURL(/result\.html\?q=HelloA/), agent(page, 'press', { key: 'Enter' })]);
});

test('hover, dblclick, a custom listbox, get and scroll', async ({ page, url }) => {
    await page.goto(url('misc.html'));
    const hovered = await agent(page, 'hover', { target: { text: 'Hover me' } });
    assert.equal(hovered.text, 'Hovered over button "Hover me".');
    assert.match((await agent(page, 'snapshot')).text, /- tooltip "Tooltip shown"/);
    await agent(page, 'dblclick', { target: { text: 'Double' } });
    assert.equal(await text(page, '#dblout'), '1');
    await agent(page, 'select', { target: { text: 'Fruit' }, values: ['pear'] });
    assert.equal(await text(page, '#fruit'), 'fruit=Pear');
    const snap = (await agent(page, 'snapshot')).text;
    assert.match(snap, /- table "Prices":\n {2}- row:\n {4}- columnheader "Item"\n {4}- columnheader "Price"\n {2}- row:\n {4}- cell "Tea"\n {4}- cell "3"/);
    assert.match(snap, /- option "Pear" \[ref=e\d+\] \[selected\]/);

    assert.equal((await agent(page, 'get', { what: 'title' })).text, 'Misc');
    assert.match((await agent(page, 'get', { what: 'url' })).text, /misc\.html$/);
    assert.equal((await agent(page, 'get', { what: 'attr', target: { text: 'Data link' }, name: 'data-kind' })).value, 'special');
    assert.match((await agent(page, 'get', { what: 'attr', target: { text: 'Data link' }, name: 'nope' })).text, /has no attribute "nope"/);
    assert.equal((await agent(page, 'get', { what: 'text', target: { selector: '#dblout' } })).text, '1');
    assert.match((await agent(page, 'get', { what: 'text' })).text, /Bottom of the page/);
    assert.match((await agent(page, 'get', { what: 'html', selector: '#dblout' })).text, /^<p id="dblout">1<\/p>$/);
    const box = await agent(page, 'get', { what: 'box', target: { text: 'Hover me' } });
    assert.equal(box.value.x, 20);
    assert.equal(box.value.y, 20);
    assert.match(await agentError(page, 'get', { what: 'value', target: { text: 'Hover me' } }), /has no value: use get text/);

    const scrolled = await agent(page, 'scroll', { dy: 500 });
    assert.equal(scrolled.y, 500);
    assert.match(scrolled.text, /^Scrolled the page to x=0, y=500 \(it is \d+ tall, the view \d+\)\.$/);
    await agent(page, 'scroll', { target: { selector: '#bottom' } });
    assert.ok(await page.evaluate(() => window.scrollY > 2500));
    await agent(page, 'scroll', {});
    await agent(page, 'scroll', { dy: -10000 });
    assert.equal(await page.evaluate(() => window.scrollY), 0);
});

test('snapshot structure: rows keep their wrapper, empty nodes go, string targets', async ({ page }) => {
    await page.setContent(`<div id="app"><div class="layout"><h2>Rows</h2>
        <div class="row"><span>Item 1</span> <button>Del</button></div>
        <div class="row"><span>Item 2</span> <button>Del</button></div>
        <p></p><div><div><div>Deep text</div></div></div></div></div>`);
    const snap = (await agent(page, 'snapshot')).text;
    assert.equal(snap, [
        '- heading "Rows" [level=2]',
        '- generic:',
        '  - text: Item 1',
        '  - button "Del" [ref=e1]',
        '- generic:',
        '  - text: Item 2',
        '  - button "Del" [ref=e2]',
        '- text: Deep text',
    ].join('\n'));
    assert.equal((await agent(page, 'click', { target: 'e2' })).text, 'Clicked button "Del".');
    assert.equal((await agent(page, 'click', { target: '@e1' })).text, 'Clicked button "Del".');
    assert.equal((await agent(page, 'get', { what: 'text', target: 'h2' })).text, 'Rows');
});

test('snapshot options: interactive, selector, maxChars', async ({ page, url }) => {
    await page.goto(url('form.html'));
    const flat = (await agent(page, 'snapshot', { interactive: true })).text;
    const lines = flat.split('\n');
    assert.ok(lines.every((l) => /^- \S+.*\[ref=e\d+\]/.test(l)), flat);
    assert.ok(lines.some((l) => /^- combobox "Size" \[ref=e\d+\]: Medium$/.test(l)));
    assert.ok(!/heading|paragraph/.test(flat));
    const part = (await agent(page, 'snapshot', { selector: 'fieldset' })).text;
    assert.match(part, /^- group "Plan":\n {2}- radio "Free"/);
    assert.equal(part.split('\n').length, 3);
    const short = (await agent(page, 'snapshot', { maxChars: 300 })).text;
    assert.ok(short.length <= 300 + 80, short);
    assert.match(short, /\n- … \(cut at \d+ characters: use selector to look at a part\)$/);
    assert.equal(await agentError(page, 'snapshot', { selector: '#nothing' }), 'Nothing on the page matches "#nothing".');
});

test('the highlight is drawn, then removed, and never read', async ({ page, url }) => {
    await page.goto(url('form.html'));
    await agent(page, 'click', { target: { text: 'Remember me' } });
    const overlay = await page.evaluate(() => {
        const el = document.querySelector('[data-sdterm-overlay]');
        return el && { parent: el.parentNode === document.documentElement, pointer: getComputedStyle(el).pointerEvents };
    });
    assert.deepEqual(overlay, { parent: true, pointer: 'none' });
    assert.doesNotMatch((await agent(page, 'get', { what: 'html' })).text, /data-sdterm-overlay/);
    assert.doesNotMatch((await agent(page, 'snapshot')).text, /overlay/);
    await page.waitForFunction(() => !document.querySelector('[data-sdterm-overlay]'), null, { timeout: 2000 });
});

test('console: levels, formatting, errors, rejections and frames', async ({ page, url }) => {
    await page.goto(url('console.html'));
    await page.waitForFunction(() => (globalThis.__sdtermConsoleLog || []).filter((m) => m.level === 'exception').length >= 2, null, { timeout: 3000 });
    const log = await page.evaluate(() => globalThis.__sdtermConsoleLog);
    const by = (re) => log.find((m) => re.test(m.text));
    assert.equal(by(/^hello/).text, 'hello 42 {"a":1,"b":[1,2]}');
    assert.equal(by(/^hello/).level, 'log');
    assert.match(by(/^hello/).source, /^http:\/\/127\.0\.0\.1:\d+\/console\.html:6:\d+$/);
    assert.equal(typeof by(/^hello/).time, 'number');
    assert.equal(by(/^cycle/).text, 'cycle {"name":"loop","self":"[Circular]"}');
    assert.equal(by(/^cycle/).level, 'info');
    assert.equal(by(/cart/).text, 'cart has 3 items!');
    assert.equal(by(/cart/).level, 'warn');
    assert.equal(by(/^debug/).text, 'debug undefined null true 10n');
    assert.equal(by(/^debug/).level, 'debug');
    assert.match(by(/TypeError: boom/).text, /^TypeError: boom\n {4}at .*console\.html:\d+:\d+$/);
    assert.equal(by(/TypeError: boom/).level, 'error');
    assert.equal(by(/^<body/).text, '<body>');
    assert.ok(by(/^x{100}/).text.length <= 10000);
    assert.equal(by(/Assertion failed/).text, 'Assertion failed: math is broken');
    const thrown = log.find((m) => m.level === 'exception' && /undefinedFunctionCall/.test(m.text));
    assert.ok(thrown, JSON.stringify(log, null, 1));
    assert.match(thrown.source, /console\.html:\d+:\d+$/);
    const rejected = log.find((m) => m.level === 'exception' && /Unhandled promise rejection: Error: nobody caught me/.test(m.text));
    assert.ok(rejected, JSON.stringify(log, null, 1));
    const frame = page.frames().find((f) => f.url().includes('console-frame'));
    const frameLog = await frame.evaluate(() => globalThis.__sdtermConsoleLog);
    assert.equal(frameLog[0].text, 'from the frame');
    // Installed once: a second run of the script adds no second wrapper.
    await page.evaluate(CONSOLE);
    await page.evaluate(() => console.log('once'));
    assert.equal((await page.evaluate(() => globalThis.__sdtermConsoleLog)).filter((m) => m.text === 'once').length, 1);
    // A message the console cannot format never reaches the page as an error.
    const ok = await page.evaluate(() => {
        const nasty = { get boom() { throw new Error('getter'); } };
        try { console.log(nasty, Symbol('s')); return true; } catch { return false; }
    });
    assert.equal(ok, true);
});

test('console: through the message handler, and a flood is counted, not sent', async ({ browser, url }) => {
    const context = await browser.newContext();
    // The app's handler exists before the script runs, as a WKScriptMessageHandler does.
    await context.addInitScript({ content: 'window.webkit = { messageHandlers: { sdtermConsole: { postMessage(m) { (window.__posted ||= []).push(m); } } } };' });
    await context.addInitScript({ content: CONSOLE });
    const page = await context.newPage();
    try {
        await page.goto(url('wait.html'));
        await page.evaluate(() => { for (let i = 0; i < 600; i++) console.log('line', i); });
        const posted = await page.evaluate(() => window.__posted.length);
        assert.equal(posted, 500);
        assert.equal(await page.evaluate(() => typeof globalThis.__sdtermConsoleLog), 'undefined');
        // The next second's first message carries the count of those that were not sent.
        await page.waitForTimeout(1100);
        await page.evaluate(() => console.log('after'));
        const tail = await page.evaluate(() => window.__posted.slice(-2));
        assert.deepEqual(tail.map((m) => [m.level, m.text]), [
            ['warn', '(100 console messages were not sent: the page wrote more than 500 a second)'],
            ['log', 'after'],
        ]);
    } finally {
        await context.close();
    }
});

// MARK: - Runner

(async () => {
    const filter = process.argv[2];
    const { webkit } = loadPlaywright();
    const [server, other] = await Promise.all([serve(), serve()]);
    const base = `http://127.0.0.1:${server.address().port}/`;
    const otherBase = `http://127.0.0.1:${other.address().port}/`;
    const browser = await webkit.launch();
    console.log(`WebKit ${browser.version()}`);
    let failed = 0, ran = 0;
    try {
        for (const t of tests) {
            if (filter && !t.name.includes(filter)) continue;
            ran++;
            const context = await browser.newContext({ viewport: { width: 1000, height: 700 } });
            await context.addInitScript({ content: CONSOLE });
            const page = await context.newPage();
            try {
                await t.fn({ page, browser, url: (p) => base + p, otherUrl: (p) => otherBase + p });
                console.log(`ok    ${t.name}`);
            } catch (e) {
                failed++;
                console.log(`FAIL  ${t.name}\n      ${String(e && e.stack || e).split('\n').join('\n      ')}`);
            } finally {
                await context.close();
            }
        }
    } finally {
        await browser.close();
        server.close();
        other.close();
    }
    console.log(`${ran - failed} of ${ran} passed`);
    process.exit(failed ? 1 : 0);
})().catch((e) => {
    console.error(e);
    process.exit(1);
});
