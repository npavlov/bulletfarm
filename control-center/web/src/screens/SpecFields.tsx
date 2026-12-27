import { Disclosure, Mono, Stack, Text, TextField } from "../design-system";
import { changedSpecFiles, type SpecFile } from "./runQuestionsData";

/** The run's spec files, each to edit in place. Shows nothing when the run offers none. */
export function SpecFields({ files, edits, disabled, onChange }: {
  files: readonly SpecFile[] | undefined;
  edits: Readonly<Record<string, string>>;
  disabled: boolean;
  onChange(path: string, content: string): void;
}) {
  if (!files || files.length === 0) return null;
  const changed = new Set(changedSpecFiles(files, edits).map(file => file.path));
  const editable = files.filter(file => file.content !== undefined);
  const other = files.filter(file => file.content === undefined);
  return <Stack gap={2}>
    <Text>
      When an answer changes what the spec asks for, change the spec here too: the code, the tests and the final gate go by
      its acceptance criteria. The change is committed on the run branch only.
    </Text>
    {editable.map(file => <Disclosure key={file.path} summary={`${file.path}${changed.has(file.path) ? " (changed)" : ""}`}>
      <TextField label={`Text of ${file.path}`} type="multiline" data rows={14} value={edits[file.path] ?? file.content ?? ""}
        disabled={disabled} onChange={value => onChange(file.path, value)} />
    </Disclosure>)}
    {other.length > 0 && <Text variant="small">
      Not shown, because they are not text or too large: {other.map((file, index) => <span key={file.path}>{index > 0 ? ", " : ""}<Mono>{file.path}</Mono></span>)}.
    </Text>}
  </Stack>;
}
