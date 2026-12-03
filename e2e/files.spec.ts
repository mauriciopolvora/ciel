import type { Locator } from "@playwright/test";
import { expect, test } from "./fixture.ts";

const sources = (clip: Locator) => clip.locator("source").evaluateAll((all) => all.map((source) => new URL(source.getAttribute("src") ?? "", document.baseURI).href));

test("the Files link scrolls to the file search clip, which plays muted inline from a source that answers", { tag: ["@verify", "@files"] }, async ({ page, isMobile, request }) => {
  await page.goto("/");
  if (isMobile) {
    await page.getByRole("button", { name: "Open menu" }).click();
  }
  await page.locator(isMobile ? "#menu" : ".nav-links").getByRole("link", { name: "Files" }).click();
  await expect(page.getByRole("heading", { level: 2, name: "Files by name, or by meaning" })).toBeInViewport();
  const clip = page.locator("#files video");
  await expect(clip).toHaveJSProperty("muted", true);
  await expect(clip).toHaveAttribute("playsinline", "");
  await expect(clip).toHaveJSProperty("controls", false);
  await expect.poll(() => clip.evaluate((video: HTMLVideoElement) => video.currentTime)).toBeGreaterThan(0);
  for (const src of [...(await sources(clip)), await clip.evaluate((video: HTMLVideoElement) => video.poster)]) {
    const response = await request.get(src);
    expect(response.status(), src).toBe(200);
    expect(response.headers()["content-type"], src).toMatch(/^(video|image)\//);
  }
});

test.describe("with reduced motion", () => {
  test.use({ contextOptions: { reducedMotion: "reduce" } });

  test("the file search clip stays on its poster and shows controls", { tag: ["@verify", "@files"] }, async ({ page }) => {
    await page.goto("/#files");
    const clip = page.locator("#files video");
    await expect(clip).toBeInViewport();
    await expect(clip).toHaveJSProperty("controls", true);
    await expect(clip).toHaveJSProperty("paused", true);
    await expect(clip).toHaveJSProperty("currentTime", 0);
  });
});
