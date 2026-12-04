import { execFileSync } from "node:child_process";
import { existsSync, lstatSync, readdirSync, readFileSync, readlinkSync, statSync } from "node:fs";
import { dirname, join, normalize } from "node:path";
import { fileURLToPath } from "node:url";

process.chdir(fileURLToPath(new URL("../..", import.meta.url)));

const cap = 4096;
const readmeCap = 6144;
const slack = 10;
const docLineCaps = {
  ".agents/skills/verify-ciel/SKILL.md": 115,
  ".agents/skills/verify-ciel/features/README.md": 41,
  ".agents/skills/verify-ciel/features/file-search.md": 35,
  ".agents/skills/verify-ciel/features/launcher-search.md": 40,
  ".agents/skills/verify-ciel/features/onboarding.md": 30,
  ".agents/skills/verify-ciel/features/open-app.md": 40,
  ".agents/skills/verify-ciel/features/settings.md": 45,
  ".agents/skills/verify-ciel/features/site.md": 45,
  ".agents/skills/verify-ciel/features/typography.md": 30,
    ".agents/skills/verify-ciel/features/window-commands.md": 41,
  ".agents/skills/verify-ciel/features/whats-new.md": 35,
  ".github/ISSUE_TEMPLATE.md": 15,
  "AGENTS.md": 45,
  "CONTRIBUTING.md": 35,
  "README.md": 85,
  "docs/artwork.md": 10,
  "docs/design-system.md": 15,
  "docs/releasing.md": 125,
};

const problems = [];
const git = (...args) => execFileSync("git", args, { encoding: "utf8", maxBuffer: 1 << 28 });
const link = (path) =>
  lstatSync(path, { throwIfNoEntry: false })?.isSymbolicLink() ? readlinkSync(path) : null;
const tracked = git("ls-files", "-z").split("\0").filter(Boolean);

if (!existsSync("AGENTS.md")) {
  problems.push("AGENTS.md is missing.");
} else if (statSync("AGENTS.md").size > cap) {
  problems.push(
    `AGENTS.md has ${statSync("AGENTS.md").size} bytes, over the ${cap} byte cap. Move each rule a machine can check into a lint rule, a test or a CI check, and cut the rest.`,
  );
}
if (existsSync("README.md") && statSync("README.md").size > readmeCap) {
  problems.push(
    `README.md has ${statSync("README.md").size} bytes, over the ${readmeCap} byte cap. Keep what a user needs to install and use Ciel, and move contributor detail to CONTRIBUTING.md.`,
  );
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

const docs = git("ls-files", "-z", "--", "*.md")
  .split("\0")
  .filter((path) => path && existsSync(path) && !lstatSync(path).isSymbolicLink());
for (const path of docs) {
  const lines = readFileSync(path, "utf8").split("\n");
  const count = lines.at(-1) === "" ? lines.length - 1 : lines.length;
  if (!(path in docLineCaps)) {
    problems.push(
      `${path} is not on the docs list in scripts/lint/check-docs.mjs. Put its facts in an existing doc, or add it to the list with a line cap.`,
    );
  } else if (count > docLineCaps[path]) {
    problems.push(
      `${path} has ${count} lines, over its cap of ${docLineCaps[path]} in scripts/lint/check-docs.mjs. Cut it, or move the part only some readers need behind a pointer.`,
    );  } else if (docLineCaps[path] > count + slack) {
    problems.push(
      `${path} has ${count} lines, ${docLineCaps[path] - count} under its cap of ${docLineCaps[path]} in scripts/lint/check-docs.mjs. Lower the cap to ${count + slack} or less, so the doc cannot grow back.`,
    );
  }
}
for (const path of Object.keys(docLineCaps)) {
  if (!docs.includes(path)) {
    problems.push(
      `${path} is on the docs list in scripts/lint/check-docs.mjs, but git does not track it. Remove it from the list.`,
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
const tails = (path) => {
  const parts = path.split("/");
  return parts.map((_, start) => parts.slice(start).join("/"));
};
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
const linkTails = [...targets].flatMap(([path, target]) =>
  tails(path).map((tail) => [tail, target]),
);
const names = new Set();
const dirNames = new Set([...trackedDirs].flatMap(tails));
const stems = new Set();
const addTails = (path) => {
  for (const tail of tails(path)) {
    names.add(tail);
  }
};
for (const path of known) {
  addTails(path);
  for (
    let dot = path.indexOf(".", path.lastIndexOf("/") + 2);
    dot > 0;
    dot = path.indexOf(".", dot + 1)
  ) {
    addTails(path.slice(0, dot));
    stems.add(path.slice(0, dot));
  }
}
const exact = (path, dir) =>
  [path, real(path)].some((each) =>
    dir ? trackedDirs.has(each) : known.has(each) || stems.has(each),
  );
const viaLink = (path, dir) =>
  linkTails.some(
    ([tail, target]) =>
      path.startsWith(`${tail}/`) && exact(join(target, path.slice(tail.length + 1)), dir),
  );
const repoPath = (word, doc) => {
  let path = word.replace(/^\(+/, "").replace(/#.*/, "");
  while (
    /[,.;:]$|\)$/.test(path) &&
    (!path.endsWith(")") || path.split(")").length > path.split("(").length)
  ) {
    path = path.slice(0, -1);
  }
  path = path.replace(/:\d+(:\d+)?$/, "");
  if (!path.includes("/") || /:\/\/|^[a-z]+:|^[~/$@-]|[*?{}<>$|=\\]|[-_]$/i.test(path)) {
    return null;
  }
  const explicit = /^\.\.?\//.test(path);
  const slash = path.endsWith("/") ? "/" : "";
  const bare = normalize(path.startsWith("../") ? join(dirname(doc), path) : path).replace(
    /\/+$/,
    "",
  );
  const [first = ""] = bare.split("/");
  if (
    first === ".." ||
    (bare.split("/").at(-1) ?? "").startsWith(".") ||
    (!explicit && !folders(doc).some((dir) => known.has(join(dir, first)))) ||
    folders(doc).some((dir) => exact(join(dir, bare), slash)) ||
    (!explicit && ((slash ? dirNames : names).has(bare) || viaLink(bare, slash)))
  ) {
    return null;
  }
  return { path, tries: folders(doc).map((dir) => `${join(dir, bare)}${slash}`) };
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
const spans = (text) => {
  const code = [];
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
      if (end) {
        code.push(text.slice(at + run.length, end.index));
        rest += " ";
      } else {
        rest += run;
      }
      at = end ? end.index + run.length : at + run.length;
    } else {
      rest += text[at];
      at += 1;
    }
  }
  return { code, rest };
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
      const { code, rest } = spans(text);
      const definition = /^ {0,3}\[(?!\^)[^\]]+\]:[ \t]*(?:<([^<>]*)>|(\S+))/.exec(text);
      const refs = [
        ...code.flatMap((span) => span.split(/[\s"']+/).map((word) => repoPath(word, doc))),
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
