package printer

import (
	"bytes"
	"encoding/base64"
	"io"
	"net"
	"testing"
)

func TestPrintRawPreservesHighBytesByteForByte(t *testing.T) {
	// Secuencia ESC/POS real con ESC @ + ESC t 2 (CP850) + bytes > 0x7F (á,é,í,ó,ú,ñ,Ñ,¿,¡)
	expected := []byte{
		0x1B, 0x40, // ESC @
		0x1B, 0x74, 0x02, // ESC t 2 (CP850)
		'C', 'e', 'r', 'r', 'a', 'j', 'e', 'r', 0xA1, 'a', ' ',
		0xA0, 0x82, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5, 0xA8, 0xAD, 0x0A,
		0x1B, 0x74, 0x10, // ESC t 16 (WPC1252)
		0xE1, 0xE9, 0xED, 0xF3, 0xFA, 0xF1, 0xD1, 0xBF, 0xA1, 0x0A,
		0x1D, 0x56, 0x42, 0x00, // GS V 66 0
	}

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("failed to listen on loopback tcp: %v", err)
	}
	defer ln.Close()

	receivedCh := make(chan []byte, 1)
	go func() {
		conn, acceptErr := ln.Accept()
		if acceptErr != nil {
			receivedCh <- nil
			return
		}
		defer conn.Close()
		buf, _ := io.ReadAll(conn)
		receivedCh <- buf
	}()

	tcpAddr := ln.Addr().(*net.TCPAddr)
	req := PrintRequest{
		PrinterType:    "network",
		Address:        "127.0.0.1",
		Port:           tcpAddr.Port,
		RawBytesBase64: base64.StdEncoding.EncodeToString(expected),
		PlainText:      "fallback-should-not-be-used",
	}

	if err := PrintRaw(req); err != nil {
		t.Fatalf("PrintRaw failed: %v", err)
	}

	got := <-receivedCh
	if !bytes.Equal(got, expected) {
		t.Fatalf("RAW ESC/POS bytes altered!\nexpected (%d): % X\ngot      (%d): % X", len(expected), expected, len(got), got)
	}
}

func TestCheckPrinterStatusAndOfflineError(t *testing.T) {
	// Puerto cerrado -> debe reportar offline y PrintRaw debe devolver PrinterOfflineError sin bloquear
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("failed to allocate test port: %v", err)
	}
	closedPort := ln.Addr().(*net.TCPAddr).Port
	_ = ln.Close()

	online, _ := CheckPrinterStatus("network", "", "127.0.0.1", closedPort)
	if online {
		t.Fatalf("expected closed TCP printer port %d to be offline", closedPort)
	}

	err = PrintRaw(PrintRequest{
		PrinterType:    "network",
		Address:        "127.0.0.1",
		Port:           closedPort,
		RawBytesBase64: base64.StdEncoding.EncodeToString([]byte("TEST")),
	})
	if err == nil || !IsPrinterOfflineError(err) {
		t.Fatalf("expected PrinterOfflineError when printer is disconnected, got: %v", err)
	}
}
