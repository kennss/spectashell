# Page agent tests

> Author: Kennt Kim · Created: 2026-10-25 · Last updated: 2026-10-25

The tests of the two scripts the app puts into a page beside a shell:
`client/sdTerm/Shared/PageAgent.js`, which lets a coding agent in the terminal take snapshots of the
page and act on it, and `client/sdTerm/Shared/PageConsole.js`, which sends the page's console to
the app. They run in WebKit, the engine of the app's web view, through Playwright.

```sh
node scripts/page-agent-test/run.js            # every test
node scripts/page-agent-test/run.js frames     # the tests whose names contain "frames"
```

The exit status is 1 when a test fails. The runner serves `fixtures/` from two local ports on
127.0.0.1 (the second is another origin, for a cross-origin frame), starts a headless WebKit, and
stops both when it ends.

Playwright is not a dependency of the repository and nothing is installed into it. The runner takes
the first of these that it finds:

- the folder named by `PLAYWRIGHT_CORE`;
- a `playwright-core` or `playwright` that Node resolves;
- the one inside a globally installed `@playwright/cli` (the `playwright-cli` tool).

WebKit itself lives in Playwright's cache in the user's home folder. If it is missing, install it
there with the same Playwright: `npx playwright install webkit`.

The agent is called as the app calls it: the whole library as the body of an async function, then
`globalThis.__sdtermAgent.run(command, args)`. The app runs it in a content world of its own, which
Playwright cannot make; here it runs in the page's world, so the tests cannot show that a page's own
scripts are kept out. The console script is added at document start in every frame, as the app's
user script is, and with no `sdtermConsole` message handler it keeps its messages in
`globalThis.__sdtermConsoleLog`; one test gives it a handler instead.

The fixtures cover a sign-in form, a React-style controlled input, links and navigation, a todo
list, shadow DOM, same-origin and cross-origin frames, hidden and covered elements, an editable
element, text that appears later, the keyboard, a dialog, a custom listbox and the console.
