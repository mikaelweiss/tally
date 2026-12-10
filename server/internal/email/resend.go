package email

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"time"
)

// ResendSender delivers Hosted Cloud OTP emails through the Resend HTTP API.
// Self-hosted servers never configure email.
type ResendSender struct {
	APIKey     string
	From       string
	Endpoint   string
	HTTPClient *http.Client
}

func NewResendSender(apiKey, from string) *ResendSender {
	if from == "" {
		from = "Tally <noreply@tally.weisssolutions.org>"
	}
	return &ResendSender{
		APIKey:     apiKey,
		From:       from,
		Endpoint:   "https://api.resend.com/emails",
		HTTPClient: &http.Client{Timeout: 10 * time.Second},
	}
}

func (r *ResendSender) SendOTP(ctx context.Context, toEmail, code string) error {
	payload := map[string]any{
		"from":    r.From,
		"to":      []string{toEmail},
		"subject": fmt.Sprintf("Your Tally sign-in code: %s", code),
		"text":    fmt.Sprintf("Your Tally sign-in code is %s.\n\nThis code expires in 15 minutes.", code),
	}
	body, err := json.Marshal(payload)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, r.Endpoint, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+r.APIKey)
	req.Header.Set("Content-Type", "application/json")

	resp, err := r.HTTPClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("resend status %d", resp.StatusCode)
	}
	return nil
}
