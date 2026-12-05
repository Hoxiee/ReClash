package core

// Temporary laboratory harness, injected through `go test -overlay`.
// It loads a profile through the same parse path the Core uses, applies it,
// opens the mixed listener, then exercises TCP and UDP through one proxy.

import (
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/hub"
	"github.com/metacubex/mihomo/listener"
	"github.com/metacubex/mihomo/tunnel"
)

type labResult struct {
	Config  string            `json:"config"`
	Proxy   string            `json:"proxy"`
	Blocked bool              `json:"blocked_control,omitempty"`
	Applied bool              `json:"applied"`
	Error   string            `json:"error,omitempty"`
	HTTP    string            `json:"http,omitempty"`
	HTTPErr string            `json:"http_error,omitempty"`
	UDP     string            `json:"udp,omitempty"`
	UDPErr  string            `json:"udp_error,omitempty"`
	Extra   map[string]string `json:"extra,omitempty"`
}

func (r *labResult) flush() {
	out := os.Getenv("LAB_JSON")
	if out == "" {
		return
	}
	data, _ := json.MarshalIndent(r, "", "  ")
	_ = os.WriteFile(out, data, 0o644)
}

func testConfigPath(t *testing.T) (string, *labResult) {
	t.Helper()
	path := os.Getenv("LAB_CONFIG")
	if path == "" {
		t.Skip("LAB_CONFIG is not set")
	}
	r := &labResult{Config: path, Proxy: os.Getenv("LAB_PROXY"), Extra: map[string]string{}}
	t.Cleanup(r.flush)
	return path, r
}

func dialTarget(t *testing.T) (string, int) {
	t.Helper()
	target := os.Getenv("LAB_TARGET")
	if target == "" {
		t.Skip("LAB_TARGET is not set")
	}
	u, err := url.Parse(target)
	if err != nil {
		t.Fatalf("LAB_TARGET: %v", err)
	}
	host, p, err := net.SplitHostPort(u.Host)
	if err != nil {
		t.Fatalf("LAB_TARGET host: %v", err)
	}
	portNum, _ := strconv.Atoi(p)
	return host, portNum
}

func waitPort(t *testing.T, addr string) {
	t.Helper()
	deadline := time.Now().Add(8 * time.Second)
	for time.Now().Before(deadline) {
		conn, err := net.DialTimeout("tcp", addr, 200*time.Millisecond)
		if err == nil {
			_ = conn.Close()
			return
		}
		time.Sleep(50 * time.Millisecond)
	}
	t.Fatalf("%s never listened", addr)
}

// TestLabProfile applies one profile and probes it. The whole lab matrix runs
// as separate processes so one crash cannot hide a later case.
func TestLabProfile(t *testing.T) {
	withValidationHome(t)
	path, r := testConfigPath(t)
	buf, err := os.ReadFile(path)
	if err != nil {
		r.Error = err.Error()
		t.Fatalf("read: %v", err)
	}
	raw, err := unmarshalRawConfig(buf)
	if err != nil {
		r.Error = "parse raw: " + err.Error()
		t.Fatalf("%s", r.Error)
	}
	if mixed := os.Getenv("LAB_MIXED"); mixed != "" {
		port, _ := strconv.Atoi(mixed)
		raw.MixedPort = port
		raw.AllowLan = false
		raw.ExternalController = ""
		raw.ExternalControllerTLS = ""
		raw.ExternalControllerUnix = ""
		raw.ExternalControllerPipe = ""
		raw.Secret = ""
	}
	if os.Getenv("LAB_BLOCK_PROXY") == "1" {
		for _, node := range raw.Proxy {
			if node["name"] == os.Getenv("LAB_PROXY") {
				node["server"] = "127.0.0.1"
				node["port"] = 1
			}
		}
	}
	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		r.Error = "parse config: " + err.Error()
		t.Fatalf("%s", r.Error)
	}
	currentConfig = cfg
	isRunning.Store(true)
	t.Cleanup(func() {
		isRunning.Store(false)
		listener.StopListener()
		currentConfig = nil
	})
	hub.ApplyConfig(cfg)
	updateListeners(cfg)
	r.Applied = true
	if hold := os.Getenv("LAB_HOLD"); hold != "" {
		waitPort(t, "127.0.0.1:"+os.Getenv("LAB_MIXED"))
		if seconds, err := strconv.Atoi(hold); err == nil {
			time.Sleep(time.Duration(seconds) * time.Second)
			return
		}
	}

	proxyName := os.Getenv("LAB_PROXY")
	if proxyName == "" {
		return
	}
	proxies := tunnel.Proxies()
	proxy, ok := proxies[proxyName]
	if !ok {
		r.Error = fmt.Sprintf("proxy %q missing; have %v", proxyName, keys(proxies))
		t.Fatalf("%s", r.Error)
	}
	r.Extra["proxy_type"] = proxy.Type().String()
	group, ok := proxies["PROXY"].(*adapter.Proxy)
	if !ok {
		t.Fatal("missing PROXY selector")
	}
	selector, ok := group.ProxyAdapter.(interface {
		Set(string) error
		Now() string
	})
	if !ok {
		t.Fatal("PROXY is not a selector")
	}
	selectMu.Lock()
	err = selector.Set(proxyName)
	selected := selector.Now()
	selectMu.Unlock()
	if err != nil {
		t.Fatalf("select %q: %v", proxyName, err)
	}
	if selected != proxyName {
		t.Fatalf("selected %q, want %q", selected, proxyName)
	}
	r.Extra["selected"] = selected

	if mixed := os.Getenv("LAB_MIXED"); mixed != "" {
		waitPort(t, "127.0.0.1:"+mixed)
		host, port := dialTarget(t)
		requestURL := fmt.Sprintf("http://%s:%d/lab", host, port)
		proxyURL, _ := url.Parse("http://127.0.0.1:" + mixed)
		httpTimeout := 12 * time.Second
		if os.Getenv("LAB_BLOCK_PROXY") == "1" {
			httpTimeout = 3 * time.Second
		}
		client := &http.Client{
			Timeout: httpTimeout,
			Transport: &http.Transport{
				Proxy:             http.ProxyURL(proxyURL),
				DisableKeepAlives: true,
				DialContext:       (&net.Dialer{Timeout: 3 * time.Second}).DialContext,
			},
		}
		resp, err := client.Get(requestURL)
		if err != nil {
			r.HTTPErr = err.Error()
		} else {
			body, readErr := io.ReadAll(io.LimitReader(resp.Body, 257))
			_ = resp.Body.Close()
			r.HTTP = fmt.Sprintf("%d %s", resp.StatusCode, strings.TrimSpace(string(body)))
			if readErr != nil || resp.StatusCode != 200 || string(body) != "RAIN-ORIGIN-OK /lab\n" {
				r.HTTPErr = fmt.Sprintf("unexpected HTTP response: status=%d body=%q read=%v", resp.StatusCode, body, readErr)
			}
		}
	}

	if udpTarget := os.Getenv("LAB_UDP_TARGET"); udpTarget != "" && os.Getenv("LAB_MIXED") != "" {
		host, portStr, _ := net.SplitHostPort(udpTarget)
		port, _ := strconv.Atoi(portStr)
		reply, err := socksUDPProbe("127.0.0.1:"+os.Getenv("LAB_MIXED"), host, port, []byte("rain-lab-udp"))
		if err != nil {
			r.UDPErr = err.Error()
		} else {
			r.UDP = string(reply)
			if r.UDP != "UDP-ECHO:rain-lab-udp" {
				r.UDPErr = "unexpected UDP payload"
			}
		}
	}

	if os.Getenv("LAB_BLOCK_PROXY") == "1" {
		if r.HTTPErr == "" || r.UDPErr == "" || r.HTTP == "200 RAIN-ORIGIN-OK /lab" || r.UDP == "UDP-ECHO:rain-lab-udp" {
			t.Fatalf("blocked proxy still carried traffic: http=%q udp=%q", r.HTTP, r.UDP)
		}
		r.Blocked = true
		return
	}
	if r.HTTP == "" || r.UDP == "" || r.HTTPErr != "" || r.UDPErr != "" || r.Error != "" {
		t.Fatalf("http=%q err=%q udp=%q err=%q config=%q", r.HTTP, r.HTTPErr, r.UDP, r.UDPErr, r.Error)
	}
}

// socksUDPProbe sends one datagram through the mixed listener the way the
// system proxy does, so the test covers tunnel admission and the outbound's
// ListenPacket path together.
func socksUDPProbe(proxyAddr, targetHost string, targetPort int, payload []byte) ([]byte, error) {
	conn, err := net.DialTimeout("tcp", proxyAddr, 5*time.Second)
	if err != nil {
		return nil, err
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(8 * time.Second))
	if _, err := conn.Write([]byte{5, 1, 0}); err != nil {
		return nil, err
	}
	greeting := make([]byte, 2)
	if _, err := io.ReadFull(conn, greeting); err != nil || greeting[0] != 5 || greeting[1] != 0 {
		return nil, fmt.Errorf("socks greeting: %v %v", greeting, err)
	}
	if _, err := conn.Write([]byte{5, 3, 0, 1, 0, 0, 0, 0, 0, 0}); err != nil {
		return nil, err
	}
	reply := make([]byte, 10)
	if _, err := io.ReadFull(conn, reply); err != nil || reply[0] != 5 || reply[1] != 0 || reply[2] != 0 || reply[3] != 1 {
		return nil, fmt.Errorf("socks associate: %v %v", reply, err)
	}
	bind := &net.UDPAddr{IP: net.IP(reply[4:8]), Port: int(binary.BigEndian.Uint16(reply[8:10]))}
	if bind.IP.IsUnspecified() {
		bind.IP = net.ParseIP("127.0.0.1")
	}
	udp, err := net.DialUDP("udp", nil, bind)
	if err != nil {
		return nil, err
	}
	defer udp.Close()
	udpTimeout := 6 * time.Second
	if os.Getenv("LAB_BLOCK_PROXY") == "1" {
		udpTimeout = 2 * time.Second
	}
	_ = udp.SetDeadline(time.Now().Add(udpTimeout))
	target := net.ParseIP(targetHost).To4()
	var packet []byte
	if target == nil {
		return nil, fmt.Errorf("LAB_UDP_TARGET must be an IPv4 literal")
	}
	packet = append(packet, 0, 0, 0, 1)
	packet = append(packet, target...)
	packet = append(packet, byte(targetPort>>8), byte(targetPort))
	packet = append(packet, payload...)
	if _, err := udp.Write(packet); err != nil {
		return nil, err
	}
	buf := make([]byte, 2048)
	n, err := udp.Read(buf)
	if err != nil {
		return nil, err
	}
	if n < 10 || buf[0] != 0 || buf[1] != 0 || buf[2] != 0 || buf[3] != 1 || !net.IP(buf[4:8]).Equal(target) || int(binary.BigEndian.Uint16(buf[8:10])) != targetPort {
		return nil, fmt.Errorf("invalid socks udp reply: %d", n)
	}
	return buf[10:n], nil
}

func keys[V any](m map[string]V) []string {
	out := make([]string, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	return out
}
