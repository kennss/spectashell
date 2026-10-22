// generate.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-23
//
// Purpose: `go generate` entry point that regenerates the app layer's message code from
// ../proto (core/buf.gen.yaml).
//
// Notes:
// - Requires `buf` on PATH. Runs from the repository root, whose buf.yaml holds the engine's
//   module too, for core.proto's import of terminal.proto. The generated files are committed.

package gen

//go:generate sh -c "cd ../.. && buf generate --template core/buf.gen.yaml"
