package main

import (
	"fmt"
	"net"
	"net/http"
	"os"
)

func main() {
	go func() {
		pc, err := net.ListenPacket("udp", "127.0.0.1:18898")
		if err != nil {
			panic(err)
		}
		buf := make([]byte, 2048)
		for {
			n, addr, err := pc.ReadFrom(buf)
			if err != nil {
				return
			}
			_, _ = pc.WriteTo(append([]byte("UDP-ECHO:"), buf[:n]...), addr)
		}
	}()
	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintln(w, "RAIN-ORIGIN-OK", r.URL.Path)
	})
	fmt.Fprintln(os.Stderr, "origin ready on 127.0.0.1:18899 and :18898/udp")
	panic(http.ListenAndServe("127.0.0.1:18899", nil))
}
