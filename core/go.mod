module github.com/kennss/sdTerm/core

go 1.26.0

tool google.golang.org/protobuf/cmd/protoc-gen-go

replace github.com/kennss/sdTerm/engine => ../engine

require (
	github.com/creack/pty v1.1.24
	github.com/kennss/sdTerm/engine v0.0.0-00010101000000-000000000000
	github.com/pkg/sftp v1.13.11
	golang.org/x/crypto v0.58.0
	golang.org/x/sys v0.49.0
	google.golang.org/protobuf v1.36.12
)

require (
	github.com/kr/fs v0.1.0 // indirect
	golang.org/x/text v0.43.0 // indirect
)
