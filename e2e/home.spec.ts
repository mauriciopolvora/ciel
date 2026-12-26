import { download, expect, test } from "./fixture.ts";

test(
  "a visitor sees the home page with its heading",
  { tag: ["@critical", "@home"] },
  async ({ page }) => {
    const response = await page.goto("/");
    expect(response?.status()).toBe(200);
    expect(response?.headers()["x-content-type-options"]).toBe("nosniff");
    await expect(
      page.getByRole("heading", { level: 1, name: "Open apps and files, move windows" }),
    ).toBeVisible();
  },
);

test.describe("without the site script", () => {
  test.use({ allowedConsole: [/Failed to load resource/] });

  test("a visitor still sees the title of the hero", { tag: "@home" }, async ({ page }) => {
    await page.route("**/assets/site.js", (route) => route.abort());
    await page.goto("/");
    await expect(
      page.getByRole("heading", { level: 1, name: "Open apps and files, move windows" }),
    ).toHaveCSS("opacity", "1");
  });
});

test(
  "every Download for Mac link goes to the latest release disk image",
  { tag: ["@critical", "@download"] },
  async ({ page }) => {
    await page.goto("/");
    // WARNING: getByRole skips the hidden link of the closed phone menu, so match the text of every link.
    const links = page.locator("a").filter({ hasText: "Download for Mac" });
    await expect(links).toHaveCount(4);
    for (const link of await links.all()) {
      await expect(link).toHaveAttribute("href", download);
    }
  },
);
