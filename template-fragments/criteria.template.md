{{ define "bulletfarm-criteria" -}}
When the spec folder holds `criteria-changes.md`, the operator changed
acceptance criteria after the feature was first published. The new texts are
binding and replace the originals wherever the spec or `design.md` still has
them: work, verify and report by the new text, copied exactly. Leave that file
as it is.
{{- end }}
