import js from "@eslint/js";
import jsxA11y from "eslint-plugin-jsx-a11y";
import reactHooks from "eslint-plugin-react-hooks";
import reactRefresh from "eslint-plugin-react-refresh";
import globals from "globals";
import tseslint from "typescript-eslint";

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
);
