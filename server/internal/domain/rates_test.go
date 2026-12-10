package domain

import "testing"

func ptr(v int64) *int64 { return &v }

func TestResolveBillableRate(t *testing.T) {
	cases := []struct {
		name         string
		in           RateInput
		wantBillable bool
		wantRate     int64
	}{
		{
			name: "project rate",
			in: RateInput{
				ProjectBillable:        true,
				ProjectRateMethod:      RateMethodProject,
				ProjectHourlyRateCents: 15000,
				ProjectTaskBillable:    true,
			},
			wantBillable: true,
			wantRate:     15000,
		},
		{
			name: "task override takes precedence over task default",
			in: RateInput{
				ProjectBillable:      true,
				ProjectRateMethod:    RateMethodTask,
				ProjectTaskBillable:  true,
				ProjectTaskRateCents: ptr(17500),
				TaskDefaultRateCents: 14000,
			},
			wantBillable: true,
			wantRate:     17500,
		},
		{
			name: "person override falls back to member default",
			in: RateInput{
				ProjectBillable:        true,
				ProjectRateMethod:      RateMethodPerson,
				ProjectTaskBillable:    true,
				MemberDefaultRateCents: 12500,
			},
			wantBillable: true,
			wantRate:     12500,
		},
		{
			name: "non-billable task zeroes rate",
			in: RateInput{
				ProjectBillable:        true,
				ProjectRateMethod:      RateMethodProject,
				ProjectHourlyRateCents: 15000,
				ProjectTaskBillable:    false,
			},
			wantBillable: false,
			wantRate:     0,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			bill, rate := ResolveBillableRate(tc.in)
			if bill != tc.wantBillable || rate != tc.wantRate {
				t.Fatalf("got (%v, %d), want (%v, %d)", bill, rate, tc.wantBillable, tc.wantRate)
			}
		})
	}
}

func TestResolveCostRateEffectiveHistory(t *testing.T) {
	history := []CostRatePoint{
		{EffectiveFrom: "2026-01-01", RateCents: 7500},
		{EffectiveFrom: "2026-06-01", RateCents: 9000},
		{EffectiveFrom: "2026-11-15", RateCents: 10500},
	}

	if got := ResolveCostRate(history, "2025-12-31"); got != 0 {
		t.Fatalf("before first effective date: got %d, want 0", got)
	}
	if got := ResolveCostRate(history, "2026-05-31"); got != 7500 {
		t.Fatalf("May rate: got %d, want 7500", got)
	}
	if got := ResolveCostRate(history, "2026-06-01"); got != 9000 {
		t.Fatalf("exact June boundary: got %d, want 9000", got)
	}
	if got := ResolveCostRate(history, "2026-12-09"); got != 10500 {
		t.Fatalf("December rate: got %d, want 10500", got)
	}
}

func TestRoundMinutesAndInvoiceTotals(t *testing.T) {
	if got := RoundMinutes(16, RoundingUp15); got != 30 {
		t.Fatalf("up_15(16): got %d, want 30", got)
	}
	if got := RoundMinutes(22, RoundingNearest15); got != 15 {
		t.Fatalf("nearest_15(22): got %d, want 15", got)
	}
	if got := RoundMinutes(23, RoundingNearest15); got != 30 {
		t.Fatalf("nearest_15(23): got %d, want 30", got)
	}

	entries := []BillableEntry{
		{
			ID: "e1", EntryDate: "2026-11-02", ProjectID: "p1", ProjectName: "Brand & Web",
			TaskID: "t1", TaskName: "Design", MemberID: "m1", MemberName: "Mikael",
			Notes: "Checkout flow", DurationMinutes: 50, BillableRateCents: 15000,
		},
		{
			ID: "e2", EntryDate: "2026-11-03", ProjectID: "p1", ProjectName: "Brand & Web",
			TaskID: "t1", TaskName: "Design", MemberID: "m1", MemberName: "Mikael",
			Notes: "Mobile pass", DurationMinutes: 35, BillableRateCents: 15000,
		},
	}

	// Up to 15 min: 50 -> 60, 35 -> 45 => 105 min @ $150/hr = $262.50 (26250 cents)
	// 10% discount (1000 bps) => -2625 => taxable 23625
	// 8% tax (800 bps) => 1890 => total 25515
	got := BuildInvoiceLines(entries, GroupByTask, RoundingUp15, 1000, 800, true)
	if len(got.Lines) != 1 {
		t.Fatalf("expected 1 grouped line, got %d", len(got.Lines))
	}
	if got.Lines[0].QuantityMinutes != 105 {
		t.Fatalf("quantity minutes: got %d, want 105", got.Lines[0].QuantityMinutes)
	}
	if got.SubtotalCents != 26250 || got.DiscountCents != 2625 || got.TaxCents != 1890 || got.TotalCents != 25515 {
		t.Fatalf("unexpected totals: %+v", got)
	}
}
