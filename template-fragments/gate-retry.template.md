{{ define "bulletfarm-gate-retry" -}}
On a gate retry, read the previous attempt with
`gc bd list --all --metadata-field bf.kind=gate_attempt --metadata-field bf.gate_root=ROOT --metadata-field bf.gate_step=STEP --json`.
Use the claimed iteration's `gc.root_bead_id` and `gc.step_id` for ROOT and STEP.
The record's `bf.gate_stdout` and `bf.gate_stderr` contain the evidence shown in the panel.
{{- end }}
