//go:build ohos_c_shared

package filtering

import (
	"context"
	"log/slog"
	"sync"

	"github.com/AdguardTeam/AdGuardHome/internal/filtering/rulelist"
)

// NewLiteFilter uses the same rule storage, custom tiers and matching logic as
// full mode. No updater, resolvers, service checks or background tasks.
func NewLiteFilter(user []byte, subscriptions [][]byte) (*DNSFilter, error) {
	lists := []Filter{{ID: rulelist.URLFilterIDCustom, Data: user}}
	for i, data := range subscriptions {
		lists = append(lists, Filter{ID: rulelist.URLFilterID(i + 1), Data: data})
	}
	d := &DNSFilter{logger: slog.New(slog.DiscardHandler), confMu: &sync.RWMutex{},
		conf: &Config{BlockingMode: BlockingModeDefault, BlockedResponseTTL: 60}}
	if err := d.initFiltering(context.Background(), nil, lists); err != nil {
		return nil, err
	}
	return d, nil
}
