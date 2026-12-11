import { execFileSync } from "node:child_process";
import { existsSync, lstatSync, readdirSync, readFileSync, readlinkSync } from "node:fs";
import { dirname, join, normalize } from "node:path";
import { fileURLToPath } from "node:url";

process.chdir(fileURLToPath(new URL("../..", import.meta.url)));

const problems = [];
const git = (...args) => execFileSync("git", args, { encoding: "utf8", maxBuffer: 1 << 28 });
const link = (path) =>
  lstatSync(path, { throwIfNoEntry: false })?.isSymbolicLink() ? readlinkSync(path) : null;
const tracked = git("ls-files", "-z").split("\0").filter(Boolean);

if (!existsSync("AGENTS.md")) {
  problems.push("AGENTS.md is missing.");
}
if (link("CLAUDE.md") !== "AGENTS.md") {
  problems.push("CLAUDE.md must be a symlink to AGENTS.md: ln -sfn AGENTS.md CLAUDE.md");
}

const dirs = (path) => (existsSync(path) ? readdirSync(path) : []);
for (const name of dirs(".agents/skills")) {
  const want = `../../.agents/skills/${name}`;
  if (link(`.claude/skills/${name}`) !== want) {
    problems.push(
      `.claude/skills/${name} must be a symlink to ${want}: ln -sfn ${want} .claude/skills/${name}`,
    );
  }
}
for (const name of dirs(".claude/skills")) {
  if (!existsSync(`.agents/skills/${name}`)) {
    problems.push(
      `.claude/skills/${name} has no .agents/skills/${name}. Move the skill to .agents/skills/${name} and link it, or delete the link.`,
    );
  }
}

const folders = (path) => {
  const list = [];
  for (let dir = dirname(path); dir !== "."; dir = dirname(dir)) {
    list.push(dir);
  }
  return [...list, "."];
};
const trackedDirs = new Set(tracked.flatMap(folders));
const known = new Set([...tracked, ...trackedDirs]);
const targets = new Map(
  tracked.flatMap((path) => {
    const to = link(path);
    const target = to === null ? "" : normalize(join(dirname(path), to));
    return to === null || to.startsWith("/") || /^\.\.(\/|$)/.test(target)
      ? []
      : [[path, target.replace(/\/+$/, "")]];
  }),
);
const real = (path) => {
  let parts = path.split("/");
  for (let at = 1, hops = 0; at <= parts.length && hops < 40; at += 1) {
    const to = targets.get(parts.slice(0, at).join("/"));
    if (to !== undefined) {
      parts = [...to.split("/"), ...parts.slice(at)].filter((part) => part !== ".");
      at = 0;
      hops += 1;
    }
  }
  return parts.join("/");
};
const decode = (text) =>
  text.replaceAll(/(?:%[0-9a-f]{2})+/gi, (run) => {
    try {
      return decodeURIComponent(run);
    } catch {
      return run;
    }
  });
const linkPath = (target, doc) => {
  const path = decode(target.replace(/[#?].*/, ""));
  const bare = normalize(join(dirname(doc), path)).replace(/\/+$/, "");
  const slash = path.endsWith("/") ? "/" : "";
  return !path ||
    /^[a-z]+:|^[/~]/i.test(path) ||
    /^\.\.(\/|$)/.test(bare) ||
    [bare, real(bare)].some((each) => (slash ? trackedDirs : known).has(each))
    ? null
    : { path, tries: [`${bare}${slash}`] };
};
const prose = (text) => {
  let rest = "";
  for (let at = 0; at < text.length;) {
    const run = /^`+/.exec(text.slice(at))?.[0];
    if (text[at] === "\\") {
      rest += text.slice(at, at + 2);
      at += 2;
    } else if (run) {
      const close = new RegExp(`(?<!\`)${run}(?!\`)`, "g");
      close.lastIndex = at + run.length;
      const end = close.exec(text);
      rest += end ? " " : run;
      at = end ? end.index + run.length : at + run.length;
    } else {
      rest += text[at];
      at += 1;
    }
  }
  return rest;
};
const asked = (path) => {
  const parts = path.replace(/\/+$/, "").split("/");
  for (let at = 1; at <= parts.length; at += 1) {
    const head = parts.slice(0, at).join("/");
    const stat = lstatSync(head, { throwIfNoEntry: false });
    if (stat?.isSymbolicLink()) {
      return head;
    }
    if (!stat?.isDirectory()) {
      break;
    }
  }
  return path;
};
const stale = [];
for (const doc of tracked.filter(
  (path) =>
    (path === "AGENTS.md" || (path.startsWith(".agents/skills/") && path.endsWith(".md"))) &&
    existsSync(path) &&
    !link(path),
)) {
  let fence = "";
  let fenceDepth = 0;
  readFileSync(doc, "utf8")
    .split(/\r?\n/)
    .forEach((text, index) => {
      const quotes = /^(?: {0,3}>[ \t]?)*/.exec(text)?.[0] ?? "";
      const depth = quotes.split(">").length - 1;
      const mark = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(text.slice(quotes.length));
      const run = mark?.[1] ?? "";
      if (fence && depth < fenceDepth) {
        fence = "";
      }
      if (!fence && run && !(run[0] === "`" && mark?.[2]?.includes("`"))) {
        fence = run;
        fenceDepth = depth;
        return;
      }
      if (fence) {
        if (
          depth === fenceDepth &&
          run[0] === fence[0] &&
          run.length >= fence.length &&
          !mark?.[2]?.trim()
        ) {
          fence = "";
        }
        return;
      }
      const rest = prose(text);
      const definition = /^ {0,3}\[(?!\^)[^\]]+\]:[ \t]*(?:<([^<>]*)>|(\S+))/.exec(text);
      const refs = [
        ...(definition ? [linkPath(definition[1] ?? definition[2], doc)] : []),
        ...[
          ...rest.matchAll(
            /\]\((?:<([^<>]*)>|((?:[^()\s]|\((?:[^()\s]|\([^()\s]*\))*\))+))(?:\s+(?:"[^"]*"|'[^']*'|\([^()]*\)))?\s*\)/g,
          ),
        ].map((match) => linkPath(match[1] ?? match[2], doc)),
      ];
      for (const ref of refs) {
        if (ref) {
          stale.push({ doc, line: index + 1, ...ref });
        }
      }
    });
}
if (stale.length) {
  let ignored = new Set();
  try {
    ignored = new Set(
      execFileSync("git", ["check-ignore", "--no-index", "--stdin", "-z"], {
        encoding: "utf8",
        maxBuffer: 1 << 30,
        input: stale
          .flatMap(({ tries }) => tries)
          .map((path) => `${asked(path)}\0`)
          .join(""),
      }).split("\0"),
    );
  } catch (error) {
    if (!(error instanceof Error && "status" in error && error.status === 1)) {
      throw error;
    }
  }
  for (const { doc, line, path } of stale.filter(
    ({ tries }) => !tries.some((path) => ignored.has(asked(path))),
  )) {
    problems.push(
      `${doc}:${line} names ${path}, but git tracks no file or folder at that path. Change it to the path that git tracks now, or remove it.`,
    );
  }
}

const fontLicences = ["Resources/Fonts/LICENSE.txt"];

try {
  const lines = execFileSync(
    "git",
    [
      "grep",
      "-nIF",
      "\u2014",
      "--",
      ".",
      ...fontLicences.map((path) => `:(exclude,literal)${path}`),
    ],
    { encoding: "utf8" },
  );
  problems.push(
    `${lines}These lines have an em dash. Use a comma, a colon or parentheses instead.`,
  );
} catch (error) {
  if (!(error instanceof Error && "status" in error && error.status === 1)) {
    throw error;
  }
}

if (problems.length) {
  console.error(problems.map((problem) => `check-docs: ${problem}`).join("\n"));
  process.exit(1);
}
