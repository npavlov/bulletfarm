import js from "@eslint/js";
import jsxA11y from "eslint-plugin-jsx-a11y";
import reactHooks from "eslint-plugin-react-hooks";
import reactRefresh from "eslint-plugin-react-refresh";
import globals from "globals";
import tseslint from "typescript-eslint";

/*
 * Screens are every source file outside src/design-system/ (tests and test
 * helpers excepted). They arrange design-system components and style nothing
 * themselves: the rules of src/design-system/README.md, enforced here as far
 * as syntax can see them. rules.test.ts checks the same sources for raw
 * colours, raw tokens, pixel font sizes and font names; screens-lint.test.ts
 * checks that these rules fire.
 */
const screenFiles = ["src/**/*.{ts,tsx}"];
const notScreens = ["src/design-system/**", "src/test/**", "**/*.test.{ts,tsx}"];

/** The native element a screen writes, and the component it should use. */
const nativeControls = {
  button: "Button or IconButton",
  input: "TextField, Checkbox, Switch or SegmentedControl",
  select: "Select",
  textarea: 'TextField type="multiline"',
  table: "DataTable",
  dialog: "Dialog or ConfirmDialog",
  a: "Link",
};

/** Style properties that belong to components (README rule 6): colour, type, borders, shadows. */
const componentStyle =
  "^(color|background.*|border.*|outline.*|box[sS]hadow|text[sS]hadow|font.*|letter[sS]pacing|line[hH]eight|opacity|fill|stroke)$";

/** An import of the design system: its index, or anything inside it. */
const designSystemImport = /(^|\/)design-system(\/|$)/;

/** Rule 7: no className or style reaching into a design-system component. */
const noDesignSystemOverrides = {
  meta: {
    type: "problem",
    docs: { description: "Disallow className and style on design-system components" },
    schema: [],
    messages: {
      override:
        "No `{{prop}}` on the design-system component <{{component}}>: if it cannot do what this screen needs, change the component (design-system/README.md rules 3, 4, 7).",
    },
  },
  create(context) {
    const components = new Set();
    const namespaces = new Set();
    const elementName = (name) =>
      name.type === "JSXMemberExpression" ? `${elementName(name.object)}.${name.property.name}` : name.name;
    return {
      ImportDeclaration(node) {
        if (!designSystemImport.test(String(node.source.value))) return;
        for (const specifier of node.specifiers) {
          (specifier.type === "ImportNamespaceSpecifier" ? namespaces : components).add(specifier.local.name);
        }
      },
      JSXOpeningElement(node) {
        let root = node.name;
        while (root.type === "JSXMemberExpression") root = root.object;
        const fromDesignSystem =
          node.name.type === "JSXIdentifier" ? components.has(node.name.name) : namespaces.has(root.name);
        if (!fromDesignSystem) return;
        for (const attribute of node.attributes) {
          if (attribute.type !== "JSXAttribute") continue;
          const prop = attribute.name.name;
          if (prop === "className" || prop === "style") {
            context.report({
              node: attribute,
              messageId: "override",
              data: { prop, component: elementName(node.name) },
            });
          }
        }
      },
    };
  },
};

export default tseslint.config(
  { ignores: ["dist", "node_modules", "coverage"] },
  {
    extends: [js.configs.recommended, ...tseslint.configs.strict, jsxA11y.flatConfigs.recommended],
    files: ["**/*.{ts,tsx}"],
    languageOptions: {
      ecmaVersion: 2022,
      globals: { ...globals.browser, ...globals.node },
    },
    plugins: {
      "react-hooks": reactHooks,
      "react-refresh": reactRefresh,
    },
    rules: {
      ...reactHooks.configs.recommended.rules,
      "react-refresh/only-export-components": [
        "warn",
        {
          allowConstantExport: true,
          // Hooks and helpers a component file exports next to its component.
          allowExportNames: ["useFieldControl", "useToast", "meterTone", "summarize", "pixelIconNames"],
        },
      ],
    },
  },
  {
    // Tests and the showcase are not hot-reloaded component modules.
    files: ["**/*.test.{ts,tsx}", "src/test/**", "src/design-system/showcase/**"],
    rules: { "react-refresh/only-export-components": "off" },
  },
  {
    // Screens: the design-system guard.
    files: screenFiles,
    ignores: notScreens,
    plugins: { "design-system": { rules: { "no-overrides": noDesignSystemOverrides } } },
    rules: {
      "design-system/no-overrides": "error",
      "no-restricted-syntax": [
        "error",
        ...Object.entries(nativeControls).map(([element, use]) => ({
          selector: `JSXOpeningElement[name.name="${element}"]`,
          message: `Screens do not write a native <${element}>: use ${use} from the design system (design-system/README.md rule 1).`,
        })),
        {
          selector: `JSXAttribute[name.name="style"] Property[key.name=/${componentStyle}/]`,
          message:
            "Screens set layout only (grid, flex, gap, width); colour, type, borders and shadows belong to components (design-system/README.md rule 6).",
        },
        {
          selector: "Literal[value=/^#(?:[0-9a-fA-F]{3,4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/]",
          message: "No raw colours outside tokens.css (design-system/README.md rule 5).",
        },
        {
          selector: "Literal[value=/(?:^|[^a-zA-Z])(?:rgba?|hsla?|oklch|lab)\\(|--bf-raw-/]",
          message: "No raw colours or --bf-raw-* tokens outside tokens.css (design-system/README.md rule 5).",
        },
        {
          selector: "TemplateElement[value.raw=/(?:^|[^a-zA-Z])(?:rgba?|hsla?|oklch|lab)\\(|--bf-raw-/]",
          message: "No raw colours or --bf-raw-* tokens outside tokens.css (design-system/README.md rule 5).",
        },
      ],
      "no-restricted-imports": [
        "error",
        {
          patterns: [
            {
              regex: "(^|/)design-system/(?!index$|setup$|showcase/)",
              message:
                "Screens import the design system from its index (design-system/README.md rule 9). Only the entry point may import setup and the showcase.",
            },
          ],
        },
      ],
    },
  },
);
