package email

import (
	"context"
	"log"
)

type LogSender struct{}

func (LogSender) SendOTP(_ context.Context, toEmail, code string) error {
	log.Printf("OTP for %s: %s", toEmail, code)
	return nil
}
