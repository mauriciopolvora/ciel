import base from "@nkzw/oxlint-config";

export default {
  extends: [base],
  categories: { correctness: "off" },
  // scripts/lint/check-types.mjs reports the compiler errors, with a baseline that only shrinks.
  options: { typeAware: true, typeCheck: false, reportUnusedDisableDirectives: "error" },
  env: { browser: true, builtin: true, es2024: true, node: true },
  ignorePatterns: ["**/node_modules/**", ".build/**", ".claude/**", "site/public/assets/lenis/**"],
  overrides: [
    { files: ["scripts/**"], rules: { "no-console": "off" } },
    {
      files: ["site/public/**"],
      globals: { Lenis: "readonly" },
      rules: { "unicorn/prefer-string-replace-all": "off" },
    },
    {
      files: [".agents/skills/*/scripts/*.js"],
      globals: {
        $: "readonly",
        Application: "readonly",
        ObjC: "readonly",
        Ref: "readonly",
        delay: "readonly",
      },
      rules: { "no-unused-vars": ["error", { varsIgnorePattern: "^run$" }] },
    },
    {
      files: ["**/*.{ts,tsx,mts,cts}"],
      rules: { "no-throw-literal": "off", "typescript/only-throw-error": "error" },
    },
    {
      files: [
        "**/*.{test,spec,integration,e2e}.{ts,tsx,mts,cts}",
        "**/__tests__/**/*.{ts,tsx,mts,cts}",
      ],
      rules: {
        "typescript/no-explicit-any": "off",
        "typescript/no-non-null-assertion": "off",
        "typescript/no-unsafe-argument": "off",
        "typescript/no-unsafe-assignment": "off",
        "typescript/no-unsafe-member-access": "off",
        "typescript/only-throw-error": "off",
        "typescript/unbound-method": "off",
      },
    },
    {
      files: ["**/*.{js,jsx,mjs,cjs}"],
      rules: {
        "typescript/no-unsafe-argument": "off",
        "typescript/no-unsafe-assignment": "off",
        "typescript/no-unsafe-call": "off",
        "typescript/no-unsafe-member-access": "off",
        "typescript/no-unsafe-return": "off",
      },
    },
  ],
  rules: {
    // Bun 1.5 rejects the preset's allowMixedPromiseArrays option.
    "@typescript-eslint/await-thenable": "error",
    "@typescript-eslint/no-misused-promises": "error",
    eqeqeq: "error",
    "import/no-self-import": "error",
    "no-eval": "error",
    "typescript/unbound-method": "error",
    "import/consistent-type-specifier-style": ["error", "prefer-top-level"],
    "typescript/consistent-type-imports": "error",
    "typescript/no-confusing-non-null-assertion": "error",
    "typescript/no-non-null-assertion": "error",
    "typescript/no-unnecessary-type-assertion": "error",
    "typescript/no-unsafe-argument": "error",
    "typescript/no-unsafe-assignment": "error",
    "typescript/no-unsafe-call": "error",
    "typescript/no-unsafe-member-access": "error",
    "typescript/no-unsafe-return": "error",
    "typescript/no-unsafe-type-assertion": "error",
    "typescript/switch-exhaustiveness-check": [
      "error",
      {
        allowDefaultCaseForExhaustiveSwitch: true,
        considerDefaultExhaustiveForUnions: true,
      },
    ],
    "no-promise-executor-return": "error",
    "typescript/no-floating-promises": "error",
    "typescript/use-unknown-in-catch-callback-variable": "error",
    "unicorn/prefer-set-has": "error",
    curly: "off",
    "typescript/consistent-type-assertions": ["error", { assertionStyle: "never" }],
  },
};
