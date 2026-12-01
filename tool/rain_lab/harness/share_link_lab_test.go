package core

import (
	"encoding/json"
	"os"
	"testing"
)

func TestLabDecodeShareLinks(t *testing.T) {
	input := os.Getenv("LAB_LINKS")
	if input == "" {
		t.Skip("LAB_LINKS is not set")
	}
	raw, err := os.ReadFile(input)
	if err != nil {
		t.Fatalf("read links: %v", err)
	}
	var lines []string
	if err := json.Unmarshal(raw, &lines); err != nil {
		t.Fatalf("decode links JSON: %v", err)
	}
	results := handleDecodeShareLinks(lines)
	output := os.Getenv("LAB_LINKS_OUT")
	if output == "" {
		t.Fatalf("LAB_LINKS_OUT is not set")
	}
	encoded, err := json.MarshalIndent(map[string]any{"decoded": results}, "", "  ")
	if err != nil {
		t.Fatalf("encode result: %v", err)
	}
	if err := os.WriteFile(output, encoded, 0o644); err != nil {
		t.Fatalf("write result: %v", err)
	}
}
