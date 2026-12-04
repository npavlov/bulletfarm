import { SegmentedControl } from "./SegmentedControl";
import { useTheme, type Theme } from "./theme";

export interface ThemeToggleProps {
  size?: "sm" | "md";
}

/**
 * Night / Day for the whole app. Sets data-theme on the root element and
 * remembers the choice on this device. One instance, in the top bar
 * (AppShell renders it).
 */
export function ThemeToggle({ size = "sm" }: ThemeToggleProps) {
  const [theme, setTheme] = useTheme();
  return (
    <SegmentedControl<Theme>
      label="Theme"
      size={size}
      value={theme}
      onChange={setTheme}
      options={[
        { value: "dark", label: "Night" },
        { value: "light", label: "Day" },
      ]}
    />
  );
}
