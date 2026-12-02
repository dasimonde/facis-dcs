package oid4vp

import (
	"bytes"
	"context"
	"strings"
	"testing"

	"goa.design/clue/log"
)

func TestRejectedPresentationIsLoggedWithoutDIDs(t *testing.T) {
	var out bytes.Buffer
	ctx := log.Context(context.Background(), log.WithOutput(&out), log.WithFormat(log.FormatJSON))

	RecordPresentationAudit(ctx, PresentationAuditEvent{
		PresentationState: "state-1",
		SubjectDID:        "did:example:subject",
		ParticipantDID:    "did:example:participant",
		ErrorMessage:      "credential status is revoked",
	})

	line := out.String()
	for _, want := range []string{`"level":"error"`, "state-1", "credential status is revoked"} {
		if !strings.Contains(line, want) {
			t.Errorf("log line lacks %q: %s", want, line)
		}
	}
	if strings.Contains(line, "did:example") {
		t.Errorf("log line holds a DID: %s", line)
	}

	out.Reset()
	RecordPresentationAudit(ctx, PresentationAuditEvent{PresentationState: "state-2", Success: true})
	if out.Len() != 0 {
		t.Errorf("accepted presentation wrote a log line: %s", out.String())
	}
}
