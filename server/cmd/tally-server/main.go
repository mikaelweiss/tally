package main

import (
	"flag"
	"io/fs"
	"log"
	"net/http"
	"time"

	"github.com/mikaelweiss/tally/server/internal/api"
	"github.com/mikaelweiss/tally/server/internal/db"
	"github.com/mikaelweiss/tally/server/web"
)

var version = "0.1.0-dev"

func main() {
	mode := flag.String("mode", string(api.ModeSelfHosted), "server mode: self-hosted or cloud")
	addr := flag.String("addr", ":8080", "HTTP listen address")
	dbPath := flag.String("db", "./tally.sqlite", "path to SQLite database file")
	flag.Parse()

	store, err := db.Open(*dbPath)
	if err != nil {
		log.Fatalf("open database: %v", err)
	}
	defer store.Close()

	var landingFS fs.FS
	if api.Mode(*mode) == api.ModeCloud {
		landingFS = web.FS
	}

	srv := api.NewServer(api.Config{
		Mode:      api.Mode(*mode),
		Version:   version,
		Store:     store,
		LandingFS: landingFS,
	})

	httpServer := &http.Server{
		Addr:              *addr,
		Handler:           srv,
		ReadHeaderTimeout: 10 * time.Second,
	}

	log.Printf("tally-server %s (%s) listening on %s", version, *mode, *addr)
	if err := httpServer.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		log.Fatalf("listen: %v", err)
	}
}
