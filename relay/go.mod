module github.com/kennss/spectashell/relay

go 1.26.0

replace github.com/kennss/spectashell-keeper => ../engine

require (
	github.com/kennss/spectashell-keeper v0.0.0-00010101000000-000000000000
	go.etcd.io/bbolt v1.5.0
)

require (
	golang.org/x/sync v0.24.0 // indirect
	golang.org/x/sys v0.49.0 // indirect
)
