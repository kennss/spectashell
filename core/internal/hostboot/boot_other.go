// boot_other.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-25
//
// Purpose: no boot id where keepers do not run (the app layer's tests build every package for
// every platform).

//go:build !linux && !darwin

package hostboot

// ID is this machine's boot: another after every restart; "" when it cannot be read.
func ID() string { return "" }
