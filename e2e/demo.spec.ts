import type { Page } from "@playwright/test";

import { expect, test } from "./fixture.ts";

test.use({ contextOptions: { reducedMotion: "reduce" } });

test.beforeEach(async ({ page }) => {
  await page.goto("/");
  await page.locator("#demo-input").click();
});

const results = (page: Page) => page.locator("#demo-results .row-title");

test(
  "Return on Left Half moves the demo window to the left half",
  { tag: ["@demo"] },
  async ({ page }) => {
    const input = page.locator("#demo-input");
    await input.pressSequentially("left half");
    await expect(
      results(page)
        .filter({ hasText: /^Left Half$/ })
        .first(),
    ).toBeVisible();
    await input.press("Enter");
    const frame = page.locator("[data-window]");
    await expect
      .poll(() =>
        frame.evaluate(({ style }: HTMLElement | SVGElement) =>
          [style.left, style.top, style.width, style.height].join(" "),
        ),
      )
      .toBe("0% 0% 50% 100%");
  },
);

test(
  "Tab cycles the demo category from All to Apps to Windows",
  { tag: ["@demo"] },
  async ({ page }) => {
    const input = page.locator("#demo-input");
    const chip = page.locator("[data-category]");
    await input.pressSequentially("safari");
    await input.press("Tab");
    await expect(chip).toHaveText(/^Apps/);
    await expect(
      results(page)
        .filter({ hasText: /^Safari$/ })
        .first(),
    ).toBeVisible();
    await input.press("Tab");
    await expect(chip).toHaveText(/^Windows/);
    await expect(page.locator("#demo-results")).toBeHidden();
  },
);

test(
  "Escape closes the demo launcher and reopens it empty and focused, and Return on Calculator opens it",
  { tag: ["@demo"] },
  async ({ page }) => {
    const input = page.locator("#demo-input");
    const launcher = page.locator("[data-launcher]");
    await input.pressSequentially("safari");
    await expect(
      results(page)
        .filter({ hasText: /^Safari$/ })
        .first(),
    ).toBeVisible();
    await launcher.evaluate((node) => {
      new MutationObserver(() => {
        if (node.classList.contains("closed")) node.setAttribute("data-was-closed", "");
      }).observe(node, { attributeFilter: ["class"] });
    });
    await input.press("Escape");
    await expect(launcher).toHaveAttribute("data-was-closed", "");
    await expect(launcher).not.toHaveClass(/\bclosed\b/);
    await expect(input).toHaveValue("");
    await expect(input).toBeFocused();
    await expect(results(page)).toHaveCount(0);
    await input.pressSequentially("calculator");
    await input.press("Enter");
    await expect(page.locator(".win-title [data-app-name]")).toHaveText("Calculator");
  },
);

test(
  "Tab and Shift+Tab leave the empty demo field, and focus stays out when Escape reopens the launcher",
  { tag: ["@demo"] },
  async ({ page }) => {
    const input = page.locator("#demo-input");
    const launcher = page.locator("[data-launcher]");
    for (const key of ["Tab", "Shift+Tab"]) {
      await input.focus();
      await input.press(key);
      await expect(input).not.toBeFocused();
    }
    await input.focus();
    await input.press("Escape");
    await expect(launcher).toHaveClass(/\bclosed\b/);
    await input.press("Tab");
    await expect(launcher).not.toHaveClass(/\bclosed\b/);
    await expect(input).not.toBeFocused();
  },
);
