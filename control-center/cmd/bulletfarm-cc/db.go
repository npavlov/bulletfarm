package main

import (
	"context"
	"flag"
	"fmt"
	"io"
	"os"

	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

func runDB(args []string, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet("db", flag.ContinueOnError)
	fs.SetOutput(stderr)
	path := fs.String("db", "", "existing control center database")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	action := fs.Arg(0)
	if *path == "" || !(action == "backup" && fs.NArg() == 2 || action == "reset" && fs.NArg() == 1) {
		fmt.Fprintln(stderr, "usage: bulletfarm-cc db --db PATH backup DESTINATION | reset")
		return 2
	}
	if _, err := os.Stat(*path); err != nil {
		fmt.Fprintln(stderr, err)
		return 2
	}
	ctx := context.Background()
	st, err := store.Open(ctx, *path)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 2
	}
	defer st.Close()
	if action == "backup" {
		err = st.Backup(ctx, fs.Arg(1))
	} else {
		err = st.ResetDerived(ctx)
	}
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	if action == "backup" {
		fmt.Fprintln(stdout, fs.Arg(1))
	} else {
		fmt.Fprintln(stdout, "Derived history reset.")
	}
	return 0
}
