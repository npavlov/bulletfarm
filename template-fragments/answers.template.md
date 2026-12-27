{{ define "bulletfarm-answers" -}}
## What the operator decided (`questions.md`)

Read `questions.md` in the spec folder first when it exists. It holds the
findings of the clarify step, the operator's answers, and the corrections made
since. They are binding:

- the last corrected answer to a question replaces every earlier one, and an
  "accepted default" is an answer like any other;
- a line under "Facts from the operator" counts like an answer;
- where the spec leaves something open, the answer decides it;
- a later note of the operator on the run (`bf.replan_note`, `bf.rework_note`)
  overrides an earlier answer.

The operator can change the spec files together with an answer. The files in the
assigned checkout are the spec of this run, also where the target branch or an
earlier receipt still says something else.
{{- end }}
