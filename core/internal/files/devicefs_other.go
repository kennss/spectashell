// devicefs_other.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-10-25
//
// Purpose: the device's files on a Unix the app does not run on (devicefs.go): no rename that
// refuses an item at its target, so none is made, nor a clone; the change time is not read.

//go:build unix && !darwin && !linux

package files

import (
	"errors"
	"syscall"
)

func renameNoReplace(from, to string) error { return errors.ErrUnsupported }

func cloneItem(from, to string) error { return errors.ErrUnsupported }

func changeTime(st *syscall.Stat_t) int64 { return 0 }
