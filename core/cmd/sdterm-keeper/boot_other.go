// boot_other.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-23
//
// Purpose: no boot id where the keeper does not run on hosts (the app layer's tests build every
// package for every platform).

//go:build !linux && !darwin

package main

func bootID() string { return "" }
