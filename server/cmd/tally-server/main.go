package main

import (
	"context"
	"flag"
	"io/fs"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/mikaelweiss/tally/server/internal/api"
	"github.com/mikaelweiss/tally/server/internal/db"
	"github.com/mikaelweiss/tally/server/internal/email"
	"github.com/mikaelweiss/tally/server/internal/watchdog"
	"github.com/mikaelweiss/tally/server/web"
)

var version = "0.1.0-dev"

func main() {
	mode := flag.String("mode", string(api.ModeSelfHosted), "server mode: self-hosted or cloud")
	addr := flag.String("addr", ":8080", "HTTP listen address")
	dbPath := flag.String("db", "./tally.sqlite", "path to SQLite database file")
	tlsCert := flag.String("tls-cert", "", "optional path to TLS certificate PEM")
	tlsKey := flag.String("tls-key", "", "optional path to TLS private key PEM")
	pushRelayURL := flag.String("push-relay-url", watchdog.DefaultRelayURL, "relay for long-timer reminders, or empty to turn them off")
	flag.Parse()

	store, err := db.Open(*dbPath)
	if err != nil {
		log.Fatalf("open database: %v", err)
	}
	defer store.Close()

	var landingFS fs.FS
	var emailSender api.EmailSender
	if api.Mode(*mode) == api.ModeCloud {
		landingFS = web.FS
		if key := os.Getenv("RESEND_API_KEY"); key != "" {
			emailSender = email.NewResendSender(key, os.Getenv("RESEND_FROM"))
		} else {
			emailSender = email.LogSender{}
			log.Printf("RESEND_API_KEY not set: sign-in codes will be printed here")
		}
	}

	srv := api.NewServer(api.Config{
		Mode:        api.Mode(*mode),
		Version:     version,
		Store:       store,
		EmailSender: emailSender,
		LandingFS:   landingFS,
		SendsPush:   *pushRelayURL != "",
		Review:      api.ReviewAccount{Email: os.Getenv("REVIEW_EMAIL"), Code: os.Getenv("REVIEW_CODE")},
	})

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	if *pushRelayURL != "" {
		wd := watchdog.New(store.DB, watchdog.NewRelay(*pushRelayURL), time.Now)
		go wd.Run(ctx, time.Minute)
	}

	httpServer := &http.Server{
		Addr:              *addr,
		Handler:           srv,
		ReadHeaderTimeout: 10 * time.Second,
	}

	go func() {
		<-ctx.Done()
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = httpServer.Shutdown(shutdownCtx)
	}()

	log.Printf("tally-server %s (%s) listening on %s", version, *mode, *addr)
	var serveErr error
	if *tlsCert != "" && *tlsKey != "" {
		serveErr = httpServer.ListenAndServeTLS(*tlsCert, *tlsKey)
	} else {
		serveErr = httpServer.ListenAndServe()
	}
	if serveErr != nil && serveErr != http.ErrServerClosed {
		log.Fatalf("listen: %v", serveErr)
	}
}
