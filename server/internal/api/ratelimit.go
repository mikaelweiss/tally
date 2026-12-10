package api

import (
	"net/http"
	"net/netip"
	"sync"
	"time"
)

const maxCodesPerVisitorPerHour = 20

// visitorLimit caps sign-in emails per visitor, whatever addresses they ask for.
// It stays in memory so the database never stores where people connect from.
type visitorLimit struct {
	mu   sync.Mutex
	sent map[string][]time.Time
}

func (l *visitorLimit) allow(visitor string, now time.Time) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	hourAgo := now.Add(-time.Hour)
	for v, times := range l.sent {
		for len(times) > 0 && !times[0].After(hourAgo) {
			times = times[1:]
		}
		if len(times) == 0 {
			delete(l.sent, v)
		} else {
			l.sent[v] = times
		}
	}
	if len(l.sent[visitor]) >= maxCodesPerVisitorPerHour {
		return false
	}
	if l.sent == nil {
		l.sent = map[string][]time.Time{}
	}
	l.sent[visitor] = append(l.sent[visitor], now)
	return true
}

// visitor identifies who is connecting. Cloudflare sets the header and replaces
// any value a visitor sends, and the cloud server only listens behind it.
func visitor(r *http.Request) string {
	addr, err := netip.ParseAddr(r.Header.Get("CF-Connecting-IP"))
	if err != nil {
		peer, err := netip.ParseAddrPort(r.RemoteAddr)
		if err != nil {
			return r.RemoteAddr
		}
		addr = peer.Addr()
	}
	addr = addr.Unmap()
	if addr.Is6() {
		// One home or phone holds a whole /64.
		if network, err := addr.Prefix(64); err == nil {
			return network.String()
		}
	}
	return addr.String()
}
