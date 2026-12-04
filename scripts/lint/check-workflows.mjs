import { execFileSync, spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { inspect } from "node:util";
import { gateForms } from "./gate-forms.mjs";
import { readYaml } from "./yaml.mjs";

process.chdir(fileURLToPath(new URL("../..", import.meta.url)));

const problems = [];
const files = execFileSync(
  "git",
  ["ls-files", "-z", "--", ".github/workflows/*.yml", ".github/workflows/*.yaml"],
  { encoding: "utf8" },
)
  .split("\0")
  .filter((file) => /^\.github\/workflows\/[^/]+$/.test(file));

const triggers = (on) => {
  if (typeof on === "string") {
    return { [on]: null };
  }
  if (Array.isArray(on)) {
    return Object.fromEntries(on.map((event) => [event, null]));
  }
  return on ?? {};
};
const lock = (concurrency) =>
  typeof concurrency === "string" ? { group: concurrency } : (concurrency ?? null);
const quoted = /'(?:[^']|'')*'/g;
const unquote = (text) => text.slice(1, -1).replaceAll("''", "'");
const strings = (text) => [...text.matchAll(quoted)].map(([match]) => unquote(match));
const formats = (name) =>
  [...name.matchAll(/format\(\s*('(?:[^']|'')*'(?:\s*,\s*'(?:[^']|'')*')*)\s*\)/gi)].map(
    ([, args]) => {
      const [pattern, ...values] = strings(args);
      return pattern.replaceAll(/\{(\d+)\}/g, (match, index) => values[index] ?? match);
    },
  );
const literals = (name) => [...strings(name), ...formats(name)];

const escape = (text) => text.replaceAll(/[.*+?^${}()|[\]\\]/g, String.raw`\$&`);
const pattern = (check) =>
  new RegExp(
    `^${check
      .split(/\$\{\{(?:'(?:[^']|'')*'|[^'}]|\}(?!\}))*\}\}/)
      .map(escape)
      .join(String.raw`[\s\S]*`)}$`,
    "i",
  );
const always = (condition) =>
  typeof condition === "string" &&
  /^\s*(always\(\)|\$\{\{\s*always\(\)\s*\}\})\s*$/.test(condition);
const isMap = (value) => Object.prototype.toString.call(value) === "[object Object]";
const strip = (text) => text.replaceAll(/^[ \t]+|[ \t]+$/g, "");
const lines = (run) =>
  (typeof run === "string" ? run : "\0").split("\n").map(strip).filter(Boolean).join("\n");
const sameEnv = (env, form) =>
  isMap(env) &&
  Object.keys(env).length === Object.keys(form).length &&
  Object.entries(form).every(
    ([name, value]) => typeof env[name] === "string" && strip(env[name]) === value,
  );
const isForm = (step) =>
  gateForms.some((form) => sameEnv(step?.env, form.env) && lines(step?.run) === lines(form.run));
const showForm = (form) =>
  `${form.use}:\n      - env:\n${Object.entries(form.env)
    .map(([name, value]) => `          ${name}: ${value}\n`)
    .join("")}        run: |\n${form.run
    .split("\n")
    .filter(Boolean)
    .map((line) => `          ${line}\n`)
    .join("")}`;
const jobKeys = ["name", "if", "needs", "runs-on", "timeout-minutes", "permissions", "steps"];
const stepKeys = ["name", "env", "run", "shell"];
const continues = (value) => value !== undefined && value !== false;
const builtinShells = new Set(["bash", "pwsh", "python", "cmd", "powershell"]);
const interpreter = /^(node|python3?|pwsh|perl|ruby|deno|bun)(\.exe)?$/;
const keepsPipefail = (shell) =>
  builtinShells.has(shell) ||
  interpreter.test(
    String(shell)
      .replaceAll(/["']/g, " ")
      .trim()
      .split(/\s+/)[0]
      ?.split(/[\\/]/)
      .pop()
      ?.toLowerCase() ?? "",
  );

const flat = (steps, label = "") =>
  (Array.isArray(steps) ? steps : []).flatMap((step, index) => {
    const at = `${label}${index + 1}`;
    const group = step?.parallel;
    return group === undefined
      ? [{ step, at }]
      : flat(Array.isArray(group) ? group : group?.steps, `${at}.`);
  });

const workflows = files.flatMap((file) => {
  let doc;
  try {
    doc = readYaml(file);
  } catch (error) {
    problems.push(
      `${file} is not valid YAML: ${error instanceof Error ? error.message : String(error)}`,
    );
    return [];
  }
  return [
    {
      file,
      on: triggers(doc.on),
      prs: ["pull_request", "pull_request_target", "workflow_call"].some(
        (event) => event in triggers(doc.on),
      ),
      jobs: Object.entries(doc.jobs ?? {}).map(([id, job]) => {
        const check = String(job?.name || id);
        const expression = check.includes("${{");
        return {
          id,
          check,
          expression,
          writes: [id, check, ...(expression ? literals(check) : [])],
          canWrite: (name) => pattern(check).test(name),
          needs: [job?.needs ?? []].flat().map(String),
          always: always(job?.if),
          matrix: job?.strategy?.matrix !== undefined,
          reusable: job?.uses !== undefined,
          continues: continues(job?.["continue-on-error"]),
          raw: job,
          shell: doc.defaults?.run?.shell,
          shellEnv:
            doc.env === undefined || isMap(doc.env)
              ? Object.keys(doc.env ?? {}).filter((name) =>
                  /^(BASH_ENV|ENV|SHELLOPTS|BASHOPTS)$|^BASH_FUNC_/.test(name),
                )
              : ["a value that is not a map of names"],
          locks: [lock(doc.concurrency), lock(job?.concurrency)].filter(Boolean),
          runs: flat(job?.steps).flatMap(({ step, at }) => {
            const shell = [step?.shell, job.defaults?.run?.shell, doc.defaults?.run?.shell].find(
              (value) => value !== undefined,
            );
            return step?.run === undefined ? [] : [{ step, at, shell }];
          }),
        };
      }),
    },
  ];
});

const waits = (lock) =>
  [undefined, false].includes(lock["cancel-in-progress"]) && lock.queue === "max";
const key = (lock) => String(lock.group ?? "").toLowerCase();
const start = (lock) => key(lock).split("${{")[0];
const dotted = (text) =>
  text.replaceAll(/\[\s*'([\w-]+)'\s*\]/g, ".$1").replaceAll(/\s*\.\s*/g, ".");
const tail = (lock) => dotted(key(lock).slice(start(lock)?.length ?? 0));
const sweep = (lock, held) =>
  /^\$\{\{\s*matrix\.[\w-]+\s*\}\}$/.test(tail(lock)) &&
  /^\$\{\{\s*github\.event\.(pull_request\.)?number\s*\}\}$/.test(tail(held));
const expressions = (lock) =>
  [...dotted(key(lock)).matchAll(/\$\{\{((?:'(?:[^']|'')*'|[^'])*?)\}\}/g)]
    .map(([, text]) => text.replaceAll(quoted, "''"))
    .join(" ");
const groups = new Set();
const teardownGroup = (lock) =>
  groups.has(key(lock)) || (start(lock) !== "" && groups.has(start(lock)));
const teardowns = new Set();
for (const { file, on, jobs } of workflows) {
  const types = (event) => [on[event]?.types ?? []].flat();
  const closing = ["pull_request", "pull_request_target"].filter((event) =>
    types(event).includes("closed"),
  );
  const teardown = /^\.github\/workflows\/preview-teardown\.ya?ml$/.test(file);
  if (teardown && closing[0] !== "pull_request") {
    problems.push(
      `${file} must run only on pull_request types [closed], so that the teardown runs when a PR closes.`,
    );
    continue;
  }
  if (!closing.length) {
    continue;
  }
  if (Object.keys(on).length !== 1 || types(closing[0]).length !== 1) {
    problems.push(
      `${file} runs on a ${closing[0]} close and on other events. Move the close to its own workflow that runs only on ${closing[0]} types [closed], so a close never writes, skips or cancels a merge-gate check.`,
    );
    continue;
  }
  if (teardown) {
    teardowns.add(file);
  }
  for (const job of jobs) {
    const other = workflows.find(
      (workflow) =>
        workflow.file !== file && workflow.jobs.some(({ writes }) => writes.includes(job.check)),
    );
    if (job.expression) {
      problems.push(
        `${file} job ${job.id} has an expression for a name. Give it a fixed name that no other workflow uses.`,
      );
    } else if (other) {
      problems.push(
        `${file} job ${job.id} writes the check ${job.check}, which a job in ${other.file} can write. Give the job a name that no other workflow uses, so a close never writes that check.`,
      );
    }
    const elsewhere = (held) =>
      workflows.some(
        (workflow) =>
          workflow.file !== file &&
          workflow.jobs.some(({ locks }) => locks.some((other) => key(other) === key(held))),
      );
    for (const held of job.locks.filter((held) => !waits(held) && elsewhere(held))) {
      problems.push(
        `${file} job ${job.id} can cancel a run in the concurrency group ${held.group}, which another workflow uses. Give it queue: max and no cancel-in-progress: true, so a close never cancels a check.`,
      );
    }
    if (!teardown) {
      continue;
    }
    const writers = new Set(
      workflows
        .filter((workflow) => workflow.file !== file)
        .flatMap((workflow) =>
          workflow.jobs.flatMap(({ locks }) =>
            locks.filter(
              (other) =>
                job.locks.some(
                  (held) =>
                    start(held) !== "" &&
                    start(other) === start(held) &&
                    (workflow.prs || !sweep(other, held)),
                ) ||
                (workflow.prs &&
                  waits(other) &&
                  start(other) !== "" &&
                  /(?<![\w.])github\.(event\.(pull_request\.)?number|head_ref|event\.pull_request\.head\.ref)\b/i.test(
                    expressions(other),
                  )),
            ),
          ),
        )
        .map(key),
    );
    const missed = [...writers].filter((group) => !job.locks.some((held) => key(held) === group));
    if (
      job.locks.some((held) =>
        /github\.(workflow|workflow_ref|workflow_sha|job|ref|ref_name|sha|run_id|run_number|run_attempt|event\.action)\b/i.test(
          dotted(String(held.group ?? "")),
        ),
      )
    ) {
      problems.push(
        `${file} job ${job.id} has a concurrency group with a github value that changes in each workflow, event or run (github.workflow, github.job, github.ref, github.sha or github.run_id and the like). Use a group text that gives the same value in the writers and the teardown.`,
      );
    }
    if (job.locks.length && missed.length) {
      problems.push(
        `${file} job ${job.id} uses no concurrency group of another workflow that can write the preview (${missed.join(", ")}). Copy the group text of the preview writers exactly, so that GitHub puts the teardown and the writers in one group.`,
      );
    }
    if (!job.locks.length || !job.locks.every(waits)) {
      problems.push(
        `${file} job ${job.id} must join the concurrency group of the preview writers with cancel-in-progress: false and queue: max, so it waits for a deploy and never replaces one.`,
      );
    }
    for (const held of job.locks) {
      groups.add(key(held));
      if (start(held)) {
        groups.add(start(held));
      }
    }
  }
}

for (const { file, jobs } of workflows.filter(({ file }) => !teardowns.has(file))) {
  for (const job of jobs) {
    for (const held of job.locks.filter((held) => teardownGroup(held) && !waits(held))) {
      problems.push(
        `${file} job ${job.id} has the concurrency group ${held.group}, which can be the group of a teardown job (it starts with the same fixed text). Give it cancel-in-progress: false and queue: max, so it never cancels a teardown midway.`,
      );
    }
  }
}

const head = spawnSync("git", ["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], {
  encoding: "utf8",
});
const main = head.status === 0 ? head.stdout.trim().replace(/^origin\//, "") : "main";
const gates = workflows.flatMap((workflow) =>
  workflow.jobs.filter(({ canWrite }) => canWrite("gate")).map((job) => ({ workflow, job })),
);
const [onlyGate] = gates;
if (!onlyGate) {
  problems.push(
    "no job writes the check gate. The ruleset of main requires only gate, so keep the gate job of .github/workflows/checks.yml.",
  );
} else if (gates.length > 1) {
  problems.push(
    `more than one job can write the check gate: ${gates.map(({ workflow, job }) => `${workflow.file} job ${job.id}`).join(", ")}. Keep one gate job, so that one job writes the required check.`,
  );
} else {
  const { workflow, job } = onlyGate;
  const at = `${workflow.file} job ${job.id}`;
  if (job.expression) {
    problems.push(
      `${at} has an expression name. Name it gate, a fixed name, so that one job writes the required check.`,
    );
  } else if (job.check !== "gate") {
    problems.push(
      `${at} writes the check ${job.check}. Name it gate, the one check that the ruleset of main requires.`,
    );
  }
  if (job.reusable) {
    problems.push(
      `${at} calls a reusable workflow, so its checks are named gate / <job>, not gate. Give the gate job its own steps.`,
    );
  }
  if (job.matrix) {
    problems.push(
      `${at} has a matrix, so each leg writes a check. Remove the matrix from the gate job.`,
    );
  }
  const pr = workflow.on.pull_request;
  const types = [pr?.types ?? []].flat();
  const branches = pr?.branches === undefined ? undefined : [pr.branches].flat().map(String);
  if (!("pull_request" in workflow.on)) {
    problems.push(
      `${workflow.file} has the gate job but does not run on pull_request, so a PR gets no gate check and cannot merge.`,
    );
  } else if (
    types.includes("closed") ||
    (types.length &&
      !["opened", "synchronize", "reopened"].every((type) => types.includes(type))) ||
    pr?.paths !== undefined ||
    pr?.["paths-ignore"] !== undefined
  ) {
    problems.push(
      `${workflow.file} has the gate job but its pull_request trigger has paths, paths-ignore, closed or types without opened, synchronize and reopened. A PR that does not start the workflow gets no gate check, and a close must not write it. Keep the default types or add to them, with no paths filter.`,
    );
  }
  if (
    "pull_request" in workflow.on &&
    (pr?.["branches-ignore"] !== undefined ||
      (branches && (!branches.includes(main) || branches.some((branch) => branch.startsWith("!")))))
  ) {
    problems.push(
      `${workflow.file} has the gate job but its pull_request trigger can skip a PR into ${main}: it has branches-ignore, branches without ${main}, or a ! pattern in branches. Remove the filter, or list ${main} in branches with no ! pattern.`,
    );
  }
  const loose = workflow.jobs.filter(
    (other) => other !== job && other.continues && job.needs.includes(other.id),
  );
  if (loose.length) {
    problems.push(
      `${at} needs ${loose.map(({ id }) => id).join(", ")}, which has continue-on-error. A failed job with continue-on-error reads success in needs.<job>.result, so remove it.`,
    );
  }
  if (job.continues) {
    problems.push(`${at} has continue-on-error. Remove it, so that a failed gate fails the check.`);
  }
  const owned = new Set([
    ...jobKeys,
    ...(job.continues ? ["continue-on-error"] : []),
    ...(job.reusable ? ["uses"] : []),
    ...(job.matrix ? ["strategy"] : []),
  ]);
  const extra = Object.keys(job.raw ?? {}).filter((name) => !owned.has(name));
  if (extra.length) {
    problems.push(
      `${at} has ${extra.join(", ")}. gate may have only ${jobKeys.join(", ")}, so that nothing outside its one step changes what it runs or how it ends.`,
    );
  }
  const steps = Array.isArray(job.raw?.steps) ? job.raw.steps : [];
  if (steps.length !== 1 && !job.reusable) {
    problems.push(
      `${at} has ${steps.length} steps. gate must have one step, the result step, so that no other step can change its result.`,
    );
  }
  if (steps.length === 1) {
    const [step] = steps;
    const keys = Object.keys(step ?? {}).filter((name) => !stepKeys.includes(name));
    if (keys.length) {
      problems.push(
        `${at} result step has ${keys.join(", ")}. The result step may have only ${stepKeys.join(", ")}, so that it always runs and its exit status is the result of gate.`,
      );
    }
    const shell = step?.shell ?? job.shell;
    if (shell !== "bash") {
      problems.push(
        `${at} result step runs with the shell ${shell ?? "that GitHub picks"}. Set shell: bash on the step or in defaults.run.shell of the workflow, the shell that the gate forms are tested with.`,
      );
    }
    if (job.shellEnv.length) {
      problems.push(
        `${at} runs in a workflow whose env sets ${job.shellEnv.join(", ")}. bash reads it before the result step, so it can change the result of gate. Set it on the steps that need it instead.`,
      );
    }
    if (!isForm(step)) {
      problems.push(
        `${at} result step is not one of the two gate forms. A lint cannot prove what other bash does with a failed job, so paste one of them as the only step of gate. The name of the step is free.\n${gateForms.map(showForm).join("")}`,
      );
    }
  }
  const matrices = workflow.jobs.filter(
    (other) => other !== job && other.matrix && job.needs.includes(other.id),
  );
  if (matrices.length) {
    problems.push(
      `${at} needs the matrix job ${matrices.map(({ id }) => id).join(", ")}. needs.<job>.result can read success when a leg was cancelled, so split the legs into jobs without a matrix.`,
    );
  }
  if (!job.always) {
    problems.push(
      `${at} must have if: always(). Without it, GitHub skips gate when a job that it needs fails, and a ruleset counts a skipped check as passed.`,
    );
  }
  if (!job.needs.some((id) => workflow.jobs.some((other) => other !== job && other.id === id))) {
    problems.push(
      `${at} needs no job of its workflow, so it judges nothing. Put gate in the workflow of the jobs that gate the merge, and make it need each of them.`,
    );
  }
  const missed = workflow.jobs.filter((other) => other !== job && !job.needs.includes(other.id));
  if (missed.length) {
    problems.push(
      `${at} does not need ${missed.map(({ id }) => id).join(", ")}. gate must need every other job of its workflow, so that each job gates the merge.`,
    );
  }
}

for (const { file, jobs } of workflows) {
  for (const job of jobs) {
    for (const { step, at, shell } of job.runs) {
      const where = `${file} job ${job.id} step ${at}${step.name ? ` (${step.name})` : ""}`;
      if (shell !== undefined && typeof shell !== "string") {
        problems.push(
          `${where} has the shell ${inspect(shell)}, which is not a text value, so this check cannot prove that it sets pipefail. Use shell: bash, which GitHub runs as bash -eo pipefail.`,
        );
      } else if (!shell || shell.includes("${{")) {
        problems.push(
          `${where} has no literal shell on the step, the job or the workflow. With no shell, GitHub runs bash -e on Linux, with no pipefail, so a failed command before a pipe passes the step. Set a literal shell, for example defaults.run.shell: bash for bash scripts.`,
        );
      } else if (!keepsPipefail(shell)) {
        problems.push(
          `${where} has the shell ${shell}. A shell other than bash, pwsh, python, cmd, powershell or a custom command that starts node, python, perl, ruby, deno or bun can run sh or bash without pipefail, so a failed command before a pipe passes the step. Use shell: bash, which GitHub runs as bash -eo pipefail.`,
        );
      }
    }
  }
}

if (problems.length) {
  console.error(problems.map((problem) => `check-workflows: ${problem}`).join("\n"));
  process.exit(1);
}
