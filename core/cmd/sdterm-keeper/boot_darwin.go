// boot_darwin.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-23
//
// Purpose: this boot's id on the Mac: kern.boottime as "seconds.microseconds", the form the app's
// BootID.swift writes for this Mac's own boot.

package main

import (
	"fmt"

	"golang.org/x/sys/unix"
)

func bootID() string {
	tv, err := unix.SysctlTimeval("kern.boottime")
	if err != nil {
		return ""
	}
	return fmt.Sprintf("%d.%06d", tv.Sec, tv.Usec)
}
