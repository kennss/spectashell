module github.com/kennss/sdTerm/core

go 1.26

tool google.golang.org/protobuf/cmd/protoc-gen-go

replace github.com/kennss/sdTerm/engine => ../engine

require (
	github.com/kennss/sdTerm/engine v0.0.0-00010101000000-000000000000
	google.golang.org/protobuf v1.36.12
)

require (
	github.com/creack/pty v1.1.24 // indirect
	golang.org/x/sys v0.47.0 // indirect
	golang.org/x/text v0.40.0 // indirect
)
