// shell_ios.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-10-25
//
// Purpose: the iPad's and iPhone's shell for their own files: none, as iOS starts no processes
// (shell.go); the work commands do elsewhere is Go's there (nocommands.go).

//go:build ios

package files

// localShell is this device's shell: none.
func localShell() shell { return nil }
