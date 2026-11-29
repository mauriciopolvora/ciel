import { readFileSync } from "node:fs";

import { isMap, isNode, isScalar, LineCounter, parseAllDocuments, visit } from "yaml";

const forms = [
  { name: "a tag", found: (node) => node.tag !== undefined },
  {
    name: "a merge key (<<)",
    found: (node) =>
      isMap(node) && node.items.some(({ key }) => isScalar(key) && key.value === "<<"),
  },
  {
    name: "a key that is not a plain string, such as an alias, a number or true",
    found: (node) =>
      isMap(node) && node.items.some(({ key }) => !isScalar(key) || typeof key.value !== "string"),
  },
];

export function readYaml(file) {
  const text = readFileSync(file, "utf8").replaceAll("\r\n", "\n");
  if (/[\r\u0085\u2028\u2029\uFEFF]/.test(text)) {
    throw new Error(
      "the file has a CR that is not part of a CRLF line end, a NEL, line separator or paragraph separator character, or a byte order mark. Save it with LF or CRLF line ends only and no byte order mark.",
    );
  }
  const lines = new LineCounter();
  const [doc, ...more] = parseAllDocuments(text, { lineCounter: lines, uniqueKeys: true });
  if (more.length) {
    throw new Error("the file has more than one YAML document. Keep one document in the file.");
  }
  if (!doc) {
    return {};
  }
  const problems = [...doc.errors, ...doc.warnings].map((error) => error.message.split("\n")[0]);
  visit(doc, (_key, node) => {
    if (!isNode(node) || !node.range) {
      return;
    }
    for (const form of forms.filter(({ found }) => found(node))) {
      problems.push(
        `line ${lines.linePos(node.range[0]).line} uses ${form.name}, which GitHub can read in a different way than this check. Write the plain value, or write each key out.`,
      );
    }
  });
  if (problems.length) {
    throw new Error(problems.join(" "));
  }
  const value = doc.toJS() ?? {};
  if (Object.getPrototypeOf(value) !== Object.prototype) {
    throw new Error("the root is not a mapping. Write the file as one block mapping.");
  }
  return value;
}
