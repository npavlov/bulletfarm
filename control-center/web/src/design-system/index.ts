/*
 * The Bullet Farm design system. Screens import from here and nowhere else
 * inside this directory. The contract is ./README.md.
 */

// Types and the state vocabulary
export type { BannerTone, ButtonTone, ControlSize, SpaceStep, StateTone, ToastTone } from "./types";
export { toneWords } from "./types";

// Theme
export { chooseTheme, useTheme, type Theme } from "./theme";

// Actions
export { Button, type ButtonProps } from "./Button";
export { IconButton, type IconButtonProps } from "./IconButton";
export { Link, type LinkProps, type LinkVariant } from "./Link";
export { Menu, type MenuItem, type MenuProps, type MenuTriggerTone } from "./Menu";

// Input
export { Field, useFieldControl, type FieldProps, type FieldControl } from "./Field";
export { TextField, type TextFieldProps, type TextFieldType } from "./TextField";
export { Select, type SelectProps, type SelectOption } from "./Select";
export { Checkbox, type CheckboxProps } from "./Checkbox";
export { Switch, type SwitchProps } from "./Switch";
export {
  SegmentedControl,
  type SegmentedControlProps,
  type SegmentOption,
  type SegmentOptions,
} from "./SegmentedControl";
export { ThemeToggle, type ThemeToggleProps } from "./ThemeToggle";
export { TagInput, type TagInputProps } from "./TagInput";

// Status and data
export { Pill, type PillProps } from "./Pill";
export { Count, type CountProps } from "./Count";
export { Stat, type StatProps } from "./Stat";
export { Meter, meterTone, type MeterProps } from "./Meter";
export { SegmentBar, type SegmentBarProps } from "./SegmentBar";
export { KeyValue, type KeyValueItem, type KeyValueProps } from "./KeyValue";
export { Mono, type MonoProps } from "./Mono";
export { DataTable, type DataTableColumn, type DataTableProps, type DataTableSort } from "./DataTable";
export { Chart, type ChartKind, type ChartProps, type ChartSeries } from "./Chart";
export { LogView, type LogViewProps } from "./LogView";
export { Markdown, type MarkdownProps } from "./Markdown";
export { Diff, type DiffProps, type DiffStatus } from "./Diff";

// Structure
export { AppShell, type AppShellProps } from "./AppShell";
export { Tabs, TabPanel, type TabItem, type TabPanelProps, type TabsProps } from "./Tabs";
export { Panel, type PanelProps } from "./Panel";
export { PageHeader, type PageHeaderCrumb, type PageHeaderProps } from "./PageHeader";
export { Text, type TextProps, type TextVariant } from "./Text";
export { FilterBar, type FilterBarProps } from "./FilterBar";
export { Stack, type StackProps } from "./Stack";
export { Row, type RowProps } from "./Row";
export { Grid, type GridProps } from "./Grid";
export { Divider } from "./Divider";
export { EmptyState, type EmptyStateProps } from "./EmptyState";

// Feedback and overlays
export { Dialog, type DialogProps } from "./Dialog";
export { ConfirmDialog, type ConfirmDialogProps } from "./ConfirmDialog";
export { Toast, ToastProvider, useToast, type ToastApi, type ToastProps } from "./Toast";
export { Banner, type BannerProps } from "./Banner";
export { Loader, type LoaderProps } from "./Loader";
export { Tooltip, type TooltipProps } from "./Tooltip";
export { Skeleton, type SkeletonProps } from "./Skeleton";
export { Timestamp, type TimestampProps } from "./Timestamp";
export { Freshness, type FreshnessProps, type FreshnessState } from "./Freshness";

// Brand and product pieces
export { Logo, type LogoProps, type LogoVariant } from "./Logo";
export { PixelIcon, pixelIconNames, type PixelIconName, type PixelIconProps, type PixelIconSize } from "./PixelIcon";
export { RunCard, type RunCardProps } from "./RunCard";
export { RunTypeCard, type RunTypeCardKind, type RunTypeCardProps } from "./RunTypeCard";
export { OrderCard, type OrderCardProps } from "./OrderCard";
export { PlanView, type PlanCrew, type PlanSkip, type PlanUnit, type PlanViewProps } from "./PlanView";
export { PairDevice, type PairDeviceProps } from "./PairDevice";
export { DeviceRow, type DeviceRowProps } from "./DeviceRow";

// Run lifecycle
export { Stepper, type StepperProps } from "./Stepper";
export { currentStep, stepStateWords, summarizeSteps, type StepperStep, type StepState } from "./stepperSteps";
// Hands-on work
export { TerminalView, type TerminalViewHandle, type TerminalViewProps, type TerminalViewState } from "./TerminalView";
// The Design & approval tab: a decision summary, disclosures, and long documents
export { Disclosure, type DisclosureProps } from "./Disclosure";
export {
  DesignDecision,
  type DesignDecisionProps,
  type DesignDecisionReturned,
  type DesignDecisionReview,
  type DesignDecisionRevision,
} from "./DesignDecision";
export type { MarkdownCodeBlock } from "./Markdown";
// The changed files viewer: its navigator, and the Diff types it shares.
export { ChangeTree, type ChangeTreeProps } from "./ChangeTree";
export { orderChangeFiles, type ChangeTreeFile, type ChangeTreeGrouping, type ChangeTreePin } from "./changeTreeModel";
export type { DiffHandle, DiffLineRef, DiffScope, DiffTarget } from "./Diff";
// Shell: technical details and per-view containment
export { ErrorBoundary, type ErrorBoundaryProps } from "./ErrorBoundary";
