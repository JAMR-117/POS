package sync

import (
	"context"
	"encoding/json"
	"path/filepath"
	"testing"
	"time"

	"pos-backend/internal/store"
)

func TestProcessBatchLocalPersistsSalesPurchasesAndAutoCut(t *testing.T) {
	tmpFile := filepath.Join(t.TempDir(), "storage_test.json")
	ls, err := store.NewStore(tmpFile)
	if err != nil {
		t.Fatalf("failed to create local store: %v", err)
	}

	svc := NewService(nil, ls)

	prodPayload, _ := json.Marshal(map[string]any{
		"id":            "P-001",
		"nombre":        "Llave R1",
		"descripcion":   "Llave R1",
		"precio_compra": 10.0,
		"precio_venta":  50.0,
		"stock_actual":  5.0,
		"es_a_granel":   0,
		"es_servicio":   0,
	})

	entradaPayload, _ := json.Marshal(map[string]any{
		"producto_id":    "P-001",
		"cantidad":       10.0,
		"costo_unitario": 15.0,
	})

	salePayload, _ := json.Marshal(map[string]any{
		"venta_id":      "V-001",
		"corte_caja_id": "SHIFT-001",
		"folio_ticket":  "TK-001",
		"totales": map[string]any{
			"subtotal": 150.0,
			"total":    150.0,
		},
		"pagos": []map[string]any{
			{"metodo": "efectivo", "monto": 150.0},
		},
		"items": []map[string]any{
			{
				"id":               "D-001",
				"producto_id":      "P-001",
				"descripcion":      "Llave R1",
				"cantidad":         3.0,
				"precio_historico": 50.0,
				"costo_historico":  15.0,
				"total_linea":      150.0,
				"es_servicio":      0,
			},
		},
		"timestamp": time.Now().UTC().Format(time.RFC3339),
	})

	cutPayload, _ := json.Marshal(map[string]any{
		"corte_caja_id":     "SHIFT-001",
		"tipo_corte":        "Z",
		"cierre_automatico": true,
		"totales": map[string]any{
			"monto_inicial":      500.0,
			"ventas_efectivo":    150.0,
			"total_ventas":       150.0,
			"total_tickets":      1,
			"efectivo_esperado":  650.0,
			"efectivo_declarado": 650.0,
			"discrepancia":       0.0,
		},
		"fecha_cierre": time.Now().UTC().Format(time.RFC3339),
	})

	req := SyncBatchRequest{
		BatchSize: 4,
		SentAt:    time.Now().UTC(),
		Events: []SyncEventDTO{
			{ID: "EV-1", EventType: "PRODUCTO_CREADO", Payload: prodPayload, CreatedAt: time.Now().UTC()},
			{ID: "EV-2", EventType: "ENTRADA_MERCANCIA", Payload: entradaPayload, CreatedAt: time.Now().UTC()},
			{ID: "EV-3", EventType: "VENTA_REGISTRADA", Payload: salePayload, CreatedAt: time.Now().UTC()},
			{ID: "EV-4", EventType: "CORTE_CAJA_REGISTRADO", Payload: cutPayload, CreatedAt: time.Now().UTC()},
		},
	}

	resp := svc.ProcessBatch(context.Background(), "TERM-TEST-01", req)
	if len(resp.Errors) != 0 {
		t.Fatalf("expected 0 sync errors, got: %+v", resp.Errors)
	}
	if len(resp.Acks) != 4 {
		t.Fatalf("expected 4 acknowledged events, got %d", len(resp.Acks))
	}

	// Reabrir store desde disco para confirmar persistencia real
	lsReopened, err := store.NewStore(tmpFile)
	if err != nil {
		t.Fatalf("failed to reopen local store: %v", err)
	}

	var foundProd *store.Product
	for _, p := range lsReopened.GetAllProducts() {
		if p.ID == "P-001" {
			cp := p
			foundProd = &cp
			break
		}
	}
	if foundProd == nil {
		t.Fatalf("expected product P-001 to persist after reopen")
	}
	// Stock: 5 + 10 (entrada) - 3 (venta) = 12
	if foundProd.StockActual != 12.0 {
		t.Fatalf("expected stock_actual 12.0, got %.2f", foundProd.StockActual)
	}
	if foundProd.PrecioCompra != 15.0 {
		t.Fatalf("expected precio_compra 15.0, got %.2f", foundProd.PrecioCompra)
	}
}
