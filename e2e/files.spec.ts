import type { Locator, Page } from "@playwright/test";
import { expect, test } from "./fixture.ts";

const sources = (clip: Locator) =>
  clip
    .locator("source")
    .evaluateAll((all) =>
      all.map((source) => new URL(source.getAttribute("src") ?? "", document.baseURI).href),
    );

const expectStillOnPosters = async (page: Page) => {
  const clips = page.locator("#files video");
  await expect(clips).toHaveCount(2);
  for (const clip of await clips.all()) {
    await clip.scrollIntoViewIfNeeded();
    await page.waitForTimeout(1000);
    await expect(clip).toHaveJSProperty("controls", true);
    await expect(clip).toHaveJSProperty("autoplay", false);
    await expect(clip).toHaveJSProperty("loop", false);
    await expect(clip).toHaveJSProperty("paused", true);
    await expect(clip).toHaveJSProperty("currentTime", 0);
  }
  return clips;
};

test(
  "the Files link scrolls to the file search and meaning search clips, which wait on their posters, muted and inline",
  { tag: ["@files"] },
  async ({ page, isMobile, request }) => {
    await page.goto("/");
    if (isMobile) {
      await page.getByRole("button", { name: "Open menu" }).click();
    }
    await page
      .locator(isMobile ? "#menu" : ".nav-links")
      .getByRole("link", { name: "Files" })
      .click();
    await expect(
      page.getByRole("heading", { level: 2, name: "Files by name, or by meaning" }),
    ).toBeInViewport();
    const clips = await expectStillOnPosters(page);
    for (const clip of await clips.all()) {
      await expect(clip).toHaveJSProperty("muted", true);
      await expect(clip).toHaveAttribute("playsinline", "");
      for (const src of [
        ...(await sources(clip)),
        await clip.evaluate((video: HTMLVideoElement) => video.poster),
      ]) {
        const response = await request.get(src);
        expect(response.status(), src).toBe(200);
        expect(response.headers()["content-type"], src).toMatch(/^(video|image)\//);
      }
    }
  },
);

const toggle = async (page: Page, clip: Locator, isMobile: boolean) => {
  if (isMobile) {
    await clip.click();
  } else {
    await clip.focus();
    await page.keyboard.press("Space");
  }
};

test(
  "a tap on a phone, or Space on a focused clip, plays the clip and pauses it again",
  { tag: ["@files"] },
  async ({ page, isMobile }) => {
    await page.goto("/#files");
    for (const clip of await (await expectStillOnPosters(page)).all()) {
      await toggle(page, clip, isMobile);
      await expect(clip).toHaveJSProperty("paused", false);
      await expect
        .poll(() => clip.evaluate((video: HTMLVideoElement) => video.currentTime))
        .toBeGreaterThan(0.3);
      await toggle(page, clip, isMobile);
      await expect(clip).toHaveJSProperty("paused", true);
      const stopped = await clip.evaluate((video: HTMLVideoElement) => video.currentTime);
      await page.waitForTimeout(500);
      await expect(clip).toHaveJSProperty("currentTime", stopped);
    }
  },
);

test(
  "a clip reached with Tab shows its whole focus ring",
  { tag: ["@files"] },
  async ({ page }) => {
    await page.goto("/#files");
    const clips = await expectStillOnPosters(page);
    for (const clip of await clips.all()) {
      for (
        let tab = 0;
        tab < 60 && !(await clip.evaluate((video) => video === document.activeElement));
        tab++
      ) {
        await page.keyboard.press("Tab");
      }
      const ring = await clip.evaluate((video) => {
        const drawer = [video, video.parentElement].find(
          (element) => element && getComputedStyle(element).outlineStyle !== "none",
        );
        if (video !== document.activeElement || !drawer) return null;
        const style = getComputedStyle(drawer);
        const reach =
          Number.parseFloat(style.outlineWidth) + Number.parseFloat(style.outlineOffset);
        const box = drawer.getBoundingClientRect();
        const clipped = [];
        for (let parent = drawer.parentElement; parent; parent = parent.parentElement) {
          const { overflowX, overflowY } = getComputedStyle(parent);
          if (overflowX === "visible" && overflowY === "visible") continue;
          const edge = parent.getBoundingClientRect();
          if (
            box.left - reach < edge.left ||
            box.right + reach > edge.right ||
            box.top - reach < edge.top ||
            box.bottom + reach > edge.bottom
          ) {
            clipped.push(parent.className || parent.tagName);
          }
        }
        return { shown: Number.parseFloat(style.outlineWidth) > 0, clipped };
      });
      expect(ring).toEqual({ shown: true, clipped: [] });
    }
  },
);

test.describe("with reduced motion", () => {
  test.use({ contextOptions: { reducedMotion: "reduce" } });

  test("the clips stay on their posters with controls", { tag: ["@files"] }, async ({ page }) => {
    await page.goto("/#files");
    await expectStillOnPosters(page);
  });
});
