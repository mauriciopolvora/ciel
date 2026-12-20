import { defineConfig, devices } from "@playwright/test";

const preview = process.env["PLAYWRIGHT_BASE_URL"];
const nightly = process.env["GITHUB_EVENT_NAME"] === "schedule";

const config = defineConfig({
  testDir: "e2e",
  forbidOnly: Boolean(process.env["CI"]),
  retries: nightly ? 1 : 0,
  reporter: process.env["CI"] ? [["list"], ["html", { open: "never" }]] : "list",
  use: {
    baseURL: preview || undefined,
    trace: nightly ? "on-first-retry" : "retain-on-failure",
    screenshot: "only-on-failure",
  },
  projects: [
    { name: "desktop", use: { ...devices["Desktop Chrome"] } },
    { name: "mobile", use: { ...devices["iPhone 15"] } },
  ],
});

if (!preview) {
  config.webServer = {
    command: `
      if command -v port-lease >/dev/null; then
        exec port-lease HTTP_PORT port-lease INSPECTOR_PORT sh -c 'exec bun run --cwd site dev --port "$HTTP_PORT" --inspector-port "$INSPECTOR_PORT"'
      fi
      exec bun run --cwd site dev --port 0 --inspector-port 0`,
    wait: { stdout: /Ready on (?<PLAYWRIGHT_TEST_BASE_URL>http:\/\/localhost:\d+)\s/ },
    timeout: 120_000,
  };
}

export default config;
