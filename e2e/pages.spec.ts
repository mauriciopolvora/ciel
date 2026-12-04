import type { Page } from "@playwright/test";
import { expect, test } from "./fixture.ts";

const featuresTop = async (page: Page) =>
  Math.abs(
    await page.locator("#features").evaluate((section) => section.getBoundingClientRect().top),
  );

test(
  "the Features link scrolls to Features, and the Privacy link opens the privacy page",
  { tag: ["@critical", "@pages"] },
  async ({ page, isMobile }) => {
    await page.goto("/");
    if (isMobile) {
      await page.getByRole("button", { name: "Open menu" }).click();
    }
    await page
      .locator(isMobile ? "#menu" : ".nav-links")
      .getByRole("link", { name: "Features" })
      .click();
    await expect.poll(() => featuresTop(page)).toBeLessThan(120);
    await page.waitForTimeout(1300);
    expect(await featuresTop(page)).toBeLessThan(120);
    await expect(
      page.getByRole("heading", { level: 2, name: "Fast at the few things it does" }),
    ).toBeInViewport();
    await page.getByRole("contentinfo").getByRole("link", { name: "Privacy" }).click();
    await expect(page).toHaveURL("/privacy");
    await expect(page).toHaveTitle("Privacy · Ciel");
    await expect(page.getByRole("heading", { level: 1, name: "Privacy" })).toBeVisible();
  },
);

test.describe("a missing page", () => {
  test.use({ allowedConsole: [/status of 404/] });

  test("answers 404 with the Page not found page", { tag: ["@pages"] }, async ({ page }) => {
    const response = await page.goto("/no-such-page");
    expect(response?.status()).toBe(404);
    await expect(page).toHaveTitle("Page not found · Ciel");
    await expect(
      page.getByRole("heading", { level: 1, name: "Ciel found nothing at this address" }),
    ).toBeVisible();
  });
});

test.describe("at phone width", () => {
  test.use({ viewport: { width: 390, height: 844 } });

  test(
    "the menu button opens the menu and Escape closes it",
    { tag: ["@pages"] },
    async ({ page }) => {
      await page.goto("/");
      const burger = page.locator(".burger");
      await burger.click();
      await expect(page.locator("#menu")).toBeVisible();
      await expect(burger).toHaveAttribute("aria-expanded", "true");
      await page.keyboard.press("Escape");
      await expect(page.locator("#menu")).toBeHidden();
      await expect(burger).toHaveAttribute("aria-expanded", "false");
    },
  );

  test(
    "a menu link reached with Tab shows its whole focus ring",
    { tag: ["@pages"] },
    async ({ page }) => {
      await page.goto("/");
      await page.locator(".burger").click();
      for (const link of await page.locator("#menu a").all()) {
        await expect(link).toHaveCSS("transform", "none");
      }
      for (
        let tab = 0;
        tab < 20 && !(await page.evaluate(() => Boolean(document.activeElement?.closest("#menu"))));
        tab++
      ) {
        await page.keyboard.press("Tab");
      }
      const ring = await page.evaluate(() => {
        const link = document.activeElement;
        const item = link?.closest("#menu li");
        if (!link || link.tagName !== "A" || !item) return null;
        const style = getComputedStyle(link);
        const reach =
          Number.parseFloat(style.outlineWidth) + Number.parseFloat(style.outlineOffset);
        const outer = link.getBoundingClientRect();
        const clip = item.getBoundingClientRect();
        return {
          shown: style.outlineStyle !== "none" && reach > 0,
          inside:
            outer.left - reach >= clip.left &&
            outer.right + reach <= clip.right &&
            outer.top - reach >= clip.top &&
            outer.bottom + reach <= clip.bottom,
        };
      });
      expect(ring).toEqual({ shown: true, inside: true });
    },
  );
});

test.describe("on a short phone screen", () => {
  test.use({ viewport: { width: 667, height: 420 } });

  test(
    "the menu starts below the header and scrolls to its last link",
    { tag: ["@pages"] },
    async ({ page, isMobile }) => {
      await page.goto("/");
      await page.locator(".burger").click();
      const menu = page.locator("#menu");
      const links = menu.locator("a");
      for (const link of await links.all()) {
        await expect(link).toHaveCSS("transform", "none");
      }
      const header = await page.locator(".nav").boundingBox();
      const first = await links.first().boundingBox();
      expect(first && header && first.y >= header.y + header.height).toBe(true);
      await expect(links.first()).toBeInViewport({ ratio: 1 });
      const covered = await menu.evaluate((node) => {
        const top = node.getBoundingClientRect().top + node.clientTop;
        const found: Array<string> = [];
        for (let offset = 0; offset <= node.scrollHeight - node.clientHeight; offset += 12) {
          node.scrollTop = offset;
          for (const link of node.querySelectorAll("a")) {
            const box = link.getBoundingClientRect();
            const from = Math.max(box.top, top);
            const to = Math.min(box.bottom, top + node.clientHeight);
            if (to - from < 2) continue;
            for (const part of [0.1, 0.5, 0.9]) {
              if (document.elementFromPoint(box.left + box.width * part, (from + to) / 2) !== link)
                found.push(`${link.textContent} at ${offset}`);
            }
          }
        }
        node.scrollTop = 0;
        return found;
      });
      expect(covered).toEqual([]);
      const last = menu.getByRole("link", { name: "Download for Mac" });
      await expect(last).not.toBeInViewport({ ratio: 1 });
      if (isMobile) {
        // WARNING: mobile WebKit in Playwright has no wheel or touch scroll, so the phone reaches the last link with Tab.
        for (
          let tab = 0;
          tab < 30 && !(await last.evaluate((link) => link === document.activeElement));
          tab++
        ) {
          await page.keyboard.press("Tab");
        }
      } else {
        await page.mouse.move(200, 300);
        await page.mouse.wheel(0, 1000);
      }
      await expect(last).toBeInViewport({ ratio: 1 });
      const hit = await last.evaluate((link) => {
        const box = link.getBoundingClientRect();
        return (
          document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2) === link
        );
      });
      expect(hit).toBe(true);
    },
  );
});
