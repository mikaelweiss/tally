package sync

import "sync"

// Hub broadcasts monotonic sync_seq wake-up notifications per workspace.
// Clients always pull full delta state via GET /sync?since={seq} upon receiving a ping.
type Hub struct {
	mu   sync.RWMutex
	subs map[string]map[chan int64]struct{}
}

func NewHub() *Hub {
	return &Hub{
		subs: make(map[string]map[chan int64]struct{}),
	}
}

// Subscribe registers a buffered notification channel for workspaceID.
func (h *Hub) Subscribe(workspaceID string) (<-chan int64, func()) {
	ch := make(chan int64, 16)
	h.mu.Lock()
	if h.subs[workspaceID] == nil {
		h.subs[workspaceID] = make(map[chan int64]struct{})
	}
	h.subs[workspaceID][ch] = struct{}{}
	h.mu.Unlock()

	cancel := func() {
		h.mu.Lock()
		if set, ok := h.subs[workspaceID]; ok {
			delete(set, ch)
			if len(set) == 0 {
				delete(h.subs, workspaceID)
			}
		}
		h.mu.Unlock()
	}
	return ch, cancel
}

// Notify wakes all subscribers for workspaceID with the new sync_seq.
func (h *Hub) Notify(workspaceID string, seq int64) {
	h.mu.RLock()
	defer h.mu.RUnlock()
	for ch := range h.subs[workspaceID] {
		select {
		case ch <- seq:
		default:
			// Replace stale buffered seq with latest so subscribers never lag or block writes.
			select {
			case <-ch:
			default:
			}
			select {
			case ch <- seq:
			default:
			}
		}
	}
}
