---
name: webapp-qa
description: Boot local dev servers and verify web applications live in Syph's browser for console errors, broken layouts, and interactive user flows.
---

# Webapp QA — Live Dev Server & In-App Browser Verification

Never claim a web UI or local app works based only on static code reading or TypeScript compilation. Run it live and inspect real DOM, console, and visual state with Syph's browser tools.

## Workflow

1. **Start or detect the local server cleanly:**
   - Check `package.json` or repo scripts first so you run the exact dev/preview command (`npm run dev`, `npx serve`, `python -m http.server`, etc.).
   - Launch long-running servers via `shell` with a short wait so Syph tracks the background command ID, then confirm the bound `http://localhost:<PORT>` port in `command_output`.

2. **Open & structurally audit in Syph's browser:**
   - Call `browser_open` with `http://localhost:<PORT>`. Check the returned title and console errors immediately.
   - Call `browser_inspect` to audit viewport dimensions, horizontal overflow leaks, broken images, heading hierarchy, computed palette/fonts, and interactive selectors.
   - Call `browser_screenshot` to visually inspect alignment, contrast, text clipping, and spacing.

3. **Exercise primary user interactions:**
   - Use `browser_interact` (`click`, `type`, `scroll`) to test key stateful flows: navigation tabs, modals/drawers, form validation, filters, and below-the-fold sections.
   - Re-run `browser_inspect` or `browser_screenshot` after state transitions to catch runtime exceptions or broken empty/error states.

4. **Fix & tear down:**
   - If any console error, uncaught exception, broken asset, or horizontal overflow appears, fix the source file and re-verify in the live browser.
   - Unless the user asked you to leave the dev server running for them, stop background servers started during QA with `stop_command` before finishing.
