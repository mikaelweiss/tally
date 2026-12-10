package domain

import (
	"fmt"
	"math"
	"sort"
	"strings"
)

// RateMethod controls how a project determines hourly billable rates.
type RateMethod string

const (
	RateMethodProject RateMethod = "project"
	RateMethodTask    RateMethod = "task"
	RateMethodPerson  RateMethod = "person"
)

// RoundingMode matches classic Harvest invoice rounding options.
type RoundingMode string

const (
	RoundingNone      RoundingMode = "none"
	RoundingNearest6  RoundingMode = "nearest_6"
	RoundingNearest15 RoundingMode = "nearest_15"
	RoundingNearest30 RoundingMode = "nearest_30"
	RoundingUp6       RoundingMode = "up_6"
	RoundingUp15      RoundingMode = "up_15"
	RoundingUp30      RoundingMode = "up_30"
)

// GroupingMode controls how uninvoiced time entries roll up into invoice line items.
type GroupingMode string

const (
	GroupByTask     GroupingMode = "task"
	GroupByProject  GroupingMode = "project"
	GroupByPerson   GroupingMode = "person"
	GroupByDetailed GroupingMode = "detailed"
	GroupByTotal    GroupingMode = "total"
)

// RateInput holds all candidate hourly rates for resolving an entry's billable rate.
type RateInput struct {
	ProjectBillable         bool
	ProjectRateMethod       RateMethod
	ProjectHourlyRateCents  int64
	ProjectTaskBillable     bool
	ProjectTaskRateCents    *int64
	TaskDefaultRateCents    int64
	ProjectMemberRateCents  *int64
	MemberDefaultRateCents  int64
}

// ResolveBillableRate resolves whether an entry is billable and its hourly rate in cents.
func ResolveBillableRate(in RateInput) (billable bool, rateCents int64) {
	if !in.ProjectBillable || !in.ProjectTaskBillable {
		return false, 0
	}
	switch in.ProjectRateMethod {
	case RateMethodTask:
		if in.ProjectTaskRateCents != nil {
			return true, *in.ProjectTaskRateCents
		}
		return true, in.TaskDefaultRateCents
	case RateMethodPerson:
		if in.ProjectMemberRateCents != nil {
			return true, *in.ProjectMemberRateCents
		}
		return true, in.MemberDefaultRateCents
	default:
		return true, in.ProjectHourlyRateCents
	}
}

// CostRatePoint is an effective-dated internal hourly cost rate for a team member.
type CostRatePoint struct {
	EffectiveFrom string // YYYY-MM-DD
	RateCents     int64
}

// ResolveCostRate picks the latest cost rate whose effective_from <= entryDate.
func ResolveCostRate(history []CostRatePoint, entryDate string) int64 {
	var bestDate string
	var bestRate int64
	found := false
	for _, pt := range history {
		if pt.EffectiveFrom <= entryDate {
			if !found || pt.EffectiveFrom >= bestDate {
				bestDate = pt.EffectiveFrom
				bestRate = pt.RateCents
				found = true
			}
		}
	}
	return bestRate
}

// RoundMinutes rounds raw duration minutes according to the selected RoundingMode.
func RoundMinutes(minutes int64, mode RoundingMode) int64 {
	if minutes <= 0 {
		return 0
	}
	var inc int64
	var roundUp bool
	switch mode {
	case RoundingNone, "":
		return minutes
	case RoundingNearest6:
		inc = 6
	case RoundingNearest15:
		inc = 15
	case RoundingNearest30:
		inc = 30
	case RoundingUp6:
		inc = 6
		roundUp = true
	case RoundingUp15:
		inc = 15
		roundUp = true
	case RoundingUp30:
		inc = 30
		roundUp = true
	default:
		return minutes
	}
	if roundUp {
		rem := minutes % inc
		if rem == 0 {
			return minutes
		}
		return minutes + (inc - rem)
	}
	// Nearest increment, half-up.
	return ((minutes + inc/2) / inc) * inc
}

// ComputeLineAmountCents calculates integer cents for minutes at an hourly rate in cents.
func ComputeLineAmountCents(minutes int64, hourlyRateCents int64) int64 {
	if minutes <= 0 || hourlyRateCents <= 0 {
		return 0
	}
	return int64(math.Round(float64(minutes) * float64(hourlyRateCents) / 60.0))
}

// BillableEntry is a flat projection of an uninvoiced billable time entry used to build invoices.
type BillableEntry struct {
	ID                string
	EntryDate         string
	ProjectID         string
	ProjectName       string
	TaskID            string
	TaskName          string
	MemberID          string
	MemberName        string
	Notes             string
	DurationMinutes   int64
	BillableRateCents int64
}

// InvoiceLine is a computed invoice line item.
type InvoiceLine struct {
	Description     string `json:"description"`
	QuantityMinutes int64  `json:"quantity_minutes"`
	UnitRateCents   int64  `json:"unit_rate_cents"`
	AmountCents     int64  `json:"amount_cents"`
}

// InvoiceTotals summarizes line-item math including discount and tax in basis points.
type InvoiceTotals struct {
	Lines         []InvoiceLine `json:"lines"`
	SubtotalCents int64         `json:"subtotal_cents"`
	DiscountCents int64         `json:"discount_cents"`
	TaxCents      int64         `json:"tax_cents"`
	TotalCents    int64         `json:"total_cents"`
}

// BuildInvoiceLines groups billable entries, applies time rounding, and computes totals.
func BuildInvoiceLines(entries []BillableEntry, grouping GroupingMode, rounding RoundingMode, discountBps, taxBps int64, includeNotes bool) InvoiceTotals {
	type bucket struct {
		key             string
		description     string
		rateCents       int64
		totalMinutes    int64
		notes           []string
		seenNotes       map[string]struct{}
		weightedCents   int64
		mixedRates      bool
	}

	buckets := map[string]*bucket{}
	var order []string

	for _, e := range entries {
		mins := RoundMinutes(e.DurationMinutes, rounding)
		if mins <= 0 {
			continue
		}
		var key, desc string
		switch grouping {
		case GroupByProject:
			key = fmt.Sprintf("p:%s:%d", e.ProjectID, e.BillableRateCents)
			desc = e.ProjectName
		case GroupByPerson:
			key = fmt.Sprintf("m:%s:%d", e.MemberID, e.BillableRateCents)
			desc = e.MemberName
		case GroupByDetailed:
			key = "d:" + e.ID
			desc = fmt.Sprintf("%s — %s (%s)", e.ProjectName, e.TaskName, e.EntryDate)
		case GroupByTotal:
			key = "total"
			desc = "Professional Services"
		default: // GroupByTask
			key = fmt.Sprintf("t:%s:%s:%d", e.ProjectID, e.TaskID, e.BillableRateCents)
			desc = fmt.Sprintf("%s — %s", e.TaskName, e.ProjectName)
		}

		b, ok := buckets[key]
		if !ok {
			b = &bucket{
				key:         key,
				description: desc,
				rateCents:   e.BillableRateCents,
				seenNotes:   map[string]struct{}{},
			}
			buckets[key] = b
			order = append(order, key)
		} else if b.rateCents != e.BillableRateCents {
			b.mixedRates = true
		}
		b.totalMinutes += mins
		b.weightedCents += ComputeLineAmountCents(mins, e.BillableRateCents)
		note := strings.TrimSpace(e.Notes)
		if includeNotes && note != "" {
			if _, exists := b.seenNotes[note]; !exists {
				b.seenNotes[note] = struct{}{}
				b.notes = append(b.notes, note)
			}
		}
	}

	if grouping != GroupByDetailed {
		sort.Strings(order)
	}

	lines := make([]InvoiceLine, 0, len(order))
	var subtotal int64
	for _, k := range order {
		b := buckets[k]
		desc := b.description
		if includeNotes && len(b.notes) > 0 {
			desc = desc + "\n" + strings.Join(b.notes, "; ")
		}
		var amount, unitRate int64
		if b.mixedRates {
			amount = b.weightedCents
			unitRate = int64(math.Round(float64(amount) * 60.0 / float64(b.totalMinutes)))
		} else {
			unitRate = b.rateCents
			amount = ComputeLineAmountCents(b.totalMinutes, unitRate)
		}
		subtotal += amount
		lines = append(lines, InvoiceLine{
			Description:     desc,
			QuantityMinutes: b.totalMinutes,
			UnitRateCents:   unitRate,
			AmountCents:     amount,
		})
	}

	discount := int64(math.Round(float64(subtotal) * float64(discountBps) / 10000.0))
	taxable := subtotal - discount
	if taxable < 0 {
		taxable = 0
	}
	tax := int64(math.Round(float64(taxable) * float64(taxBps) / 10000.0))
	total := taxable + tax

	return InvoiceTotals{
		Lines:         lines,
		SubtotalCents: subtotal,
		DiscountCents: discount,
		TaxCents:      tax,
		TotalCents:    total,
	}
}
