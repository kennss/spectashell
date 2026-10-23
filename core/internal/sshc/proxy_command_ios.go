// proxy_command_ios.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-23
//
// Purpose: ProxyCommand on iOS, which runs no programs: an error that says so (Docs/DESIGN.md §5.2).

//go:build ios

package sshc

import (
	"context"
	"errors"
	"net"
)

func proxyCommand(context.Context, string) (net.Conn, error) {
	return nil, errors.New("ProxyCommand runs a program, which an iPad or iPhone cannot")
}
