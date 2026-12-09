package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
)

func TestSystemdPasswordDeploymentWithoutAccess(t *testing.T) {
	home := t.TempDir()
	a := newHeadlessSetup(home, home)
	if a == nil {
		t.Skip("Linux systemd setup")
	}
	if err := os.MkdirAll(filepath.Join(home, "public"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(home, "public", "index.html"), nil, 0600); err != nil {
		t.Fatal(err)
	}
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := listener.Addr().(*net.TCPAddr).Port
	listener.Close()
	const account, zone, tunnel = "account-0001", "zone-0000001", "tunnel-000001"
	const host, token = "owner.fixture.invalid", "fixture_cloudflare_token"
	const password, newPassword = "synthetic remote password", "synthetic replacement password"

	var local *localAuthenticator
	var ready, failDNS, failRestart bool
	a.systemd.run = func(args ...string) error {
		if args[0] == "restart" && failRestart {
			failRestart = false
			return errors.New("fixture restart failed")
		}
		return nil
	}
	a.systemd.ready = func(_ context.Context, receipt *desktopDeploymentReceipt) error {
		values := receipt.Local.Environment
		for _, value := range []string{`CODEX_WEBUI_AUTH_MODE="webui-password"`, `CODEX_WEBUI_AUTH_SESSION_DAYS="7"`, `CODEX_WEBUI_PUBLIC_ORIGIN="https://` + host + `"`} {
			if !strings.Contains(values, value) {
				return fmt.Errorf("missing protected service setting %s", value)
			}
		}
		if strings.Contains(values, "CF_ACCESS_") {
			return errors.New("Access configuration leaked into password service")
		}
		t.Setenv("CODEX_WEBUI_AUTH_MODE", "webui-password")
		t.Setenv("CODEX_WEBUI_PUBLIC_ORIGIN", "https://"+host)
		t.Setenv("CODEX_WEBUI_AUTH_SESSION_DAYS", "7")
		var err error
		local, err = loadLocalAuth(receipt.AuthStore, "", true)
		ready = err == nil
		return err
	}
	a.managed.publicTransport = desktopCloudFixture(func(request *http.Request) (*http.Response, error) {
		if request.URL.Host != host || request.URL.Path != "/api/auth/status" || !ready {
			return nil, errors.New("unexpected public probe")
		}
		reply := httptest.NewRecorder()
		local.http(reply, request)
		return reply.Result(), nil
	})

	var mu sync.Mutex
	records := []map[string]any{}
	var accessCalls int
	config := map[string]any{"ingress": []any{map[string]any{"service": "http_status:404"}}}
	const base = "/client/v4/accounts/" + account + "/cfd_tunnel/" + tunnel
	const dnsPath = "/client/v4/zones/" + zone + "/dns_records"
	transport := desktopCloudFixture(func(request *http.Request) (*http.Response, error) {
		mu.Lock()
		defer mu.Unlock()
		if strings.Contains(request.URL.Path, "/access/") {
			accessCalls++
			return nil, errors.New("fixture token has no Access permission")
		}
		switch request.URL.Path {
		case "/client/v4/accounts":
			return cloudFixtureResponse([]map[string]string{{"id": account, "name": "Fixture"}})
		case "/client/v4/zones/" + zone:
			return cloudFixtureResponse(map[string]any{"name": "fixture.invalid", "account": map[string]string{"id": account}})
		case base:
			return cloudFixtureResponse(map[string]any{"remote_config": true, "status": "healthy"})
		case base + "/connections":
			return cloudFixtureResponse([]any{})
		case base + "/configurations":
			if request.Method == http.MethodPut {
				var update struct{ Config map[string]any }
				if err := json.NewDecoder(request.Body).Decode(&update); err != nil {
					return nil, err
				}
				for _, rule := range cloudArray(update.Config["ingress"]) {
					if cloudObject(rule)["hostname"] == host {
						origin := cloudObject(cloudObject(rule)["originRequest"])
						if !ready || origin["httpHostHeader"] != host || origin["access"] != nil {
							return nil, errors.New("route published without password readiness")
						}
					}
				}
				config = update.Config
			}
			return cloudFixtureResponse(map[string]any{"config": config})
		case dnsPath:
			if request.Method == http.MethodPost {
				if !ready || failDNS {
					return nil, errors.New("fixture DNS write failed")
				}
				var record map[string]any
				if err := json.NewDecoder(request.Body).Decode(&record); err != nil {
					return nil, err
				}
				record["id"] = "dns-000001"
				records = []map[string]any{record}
				return cloudFixtureResponse(record)
			}
			return cloudFixtureResponse(records)
		case dnsPath + "/dns-000001":
			records = []map[string]any{}
			return cloudFixtureResponse(map[string]string{"id": "dns-000001"})
		default:
			return nil, fmt.Errorf("unhandled fixture request %s", request.URL.Path)
		}
	})
	a.managed.client.transport = transport
	if _, err := a.cloudConnect(t.Context(), token, "password", true); err != nil {
		t.Fatal(err)
	}
	client, _ := a.cloudClient()
	input := fmt.Sprintf(`{"accountId":%q,"zoneId":%q,"tunnelId":%q,"tunnelMode":"existing","confirmLocal":true,"hostname":%q,"port":%d,"authMode":"password","sessionDays":7,"password":%q,"passwordConfirm":%q}`, account, zone, tunnel, host, port, password, password)
	preview := func() *desktopCloudPlan {
		t.Helper()
		if _, err := a.cloudPreview(t.Context(), json.RawMessage(input), false); err != nil {
			t.Fatal(err)
		}
		return a.managed.plan
	}
	failDNS = true
	if err := a.cloudApply(t.Context(), client, preview()); err == nil {
		t.Fatal("expected DNS failure")
	}
	receipt, err := a.readDeployment()
	if err != nil || receipt.Phase != "removed" || len(cloudArray(config["ingress"])) != 1 {
		t.Fatalf("failed apply left resources: %#v %v", receipt, err)
	}
	if _, err := os.Stat(receipt.AuthStore); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("failed apply left password store: %v", err)
	}
	failDNS, ready = false, false
	if err := a.cloudApply(t.Context(), client, preview()); err != nil {
		t.Fatal(err)
	}
	receipt, err = a.readDeployment()
	if err != nil || receipt.Phase != "complete" || a.managed.verification != "password-required" || len(records) != 1 {
		t.Fatalf("setup incomplete: %#v %v", receipt, err)
	}
	for _, path := range []string{receipt.AuthStore, a.systemd.envPath(), filepath.Join(a.directory, "setup-state.json")} {
		value, err := readDesktopFile(path, true)
		if err != nil || len(value) == 0 || strings.Contains(string(value), password) {
			t.Fatalf("unexpected credential persistence %s: %v", path, err)
		}
	}
	login := func(password string, expected int) []*http.Cookie {
		t.Helper()
		probe := httptest.NewRequest("POST", "https://"+host+"/api/auth/login", strings.NewReader(fmt.Sprintf(`{"password":%q}`, password)))
		probe.Header.Set("Origin", "https://"+host)
		reply := httptest.NewRecorder()
		local.http(reply, probe)
		if reply.Code != expected {
			t.Fatalf("unexpected login result: %d %s", reply.Code, reply.Body.String())
		}
		return reply.Result().Cookies()
	}
	cookies := login(password, 200)
	request := httptest.NewRequest("GET", "https://"+host+"/api/health", nil)
	request.AddCookie(cookies[0])
	failRestart = true
	if err := a.resetManagedPassword(t.Context(), newPassword); err == nil || !local.authenticate(request).ok {
		t.Fatalf("failed rotation did not restore the previous session: %v", err)
	}
	if err := a.resetManagedPassword(t.Context(), newPassword); err != nil {
		t.Fatal(err)
	}
	if local.authenticate(request).ok {
		t.Fatal("previous password session survived rotation")
	}
	login(password, 401)
	login(newPassword, 200)
	if err := a.cloudCleanup(t.Context(), client, receipt); err != nil {
		t.Fatal(err)
	}
	if accessCalls != 0 || len(records) != 0 || len(cloudArray(config["ingress"])) != 1 {
		t.Fatalf("unexpected Access requests or residual Cloudflare resources: %d", accessCalls)
	}
}

type desktopCloudFixture func(*http.Request) (*http.Response, error)

func (f desktopCloudFixture) RoundTrip(request *http.Request) (*http.Response, error) {
	return f(request)
}

func cloudFixtureResponse(result any) (*http.Response, error) {
	body, err := json.Marshal(map[string]any{"success": true, "result": result})
	if err != nil {
		return nil, err
	}
	return &http.Response{StatusCode: http.StatusOK, Header: http.Header{"Content-Type": {"application/json"}}, Body: io.NopCloser(strings.NewReader(string(body)))}, nil
}

func TestDesktopCloudPreviewKeepsMutationsBehindConfirmation(t *testing.T) {
	home := t.TempDir()
	directory := desktopDirectory(home)
	if err := ensureDesktopDirectory(directory); err != nil {
		t.Fatal(err)
	}
	probe, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := probe.Addr().(*net.TCPAddr).Port
	probe.Close()
	const account, zone, token = "account-0001", "zone-0000001", "fixture_cloudflare_token"
	const prefix = "/client/v4"
	var conflict atomic.Bool
	client := desktopCloud{token: token, transport: desktopCloudFixture(func(request *http.Request) (*http.Response, error) {
		if request.Method != http.MethodGet || request.Host != "api.cloudflare.com" || request.Header.Get("Authorization") != "Bearer "+token {
			return nil, fmt.Errorf("Unconfirmed or misdirected request: %s %s", request.Method, request.URL.Path)
		}
		switch request.URL.Path {
		case prefix + "/zones/" + zone:
			return cloudFixtureResponse(map[string]any{"name": "fixture.example", "account": map[string]string{"id": account}})
		case prefix + "/accounts/" + account + "/access/organizations":
			return cloudFixtureResponse(map[string]string{"auth_domain": "fixture.cloudflareaccess.com"})
		case prefix + "/accounts/" + account + "/access/apps":
			if conflict.Load() {
				return cloudFixtureResponse([]any{map[string]string{"id": "foreign-app", "domain": "*.fixture.example"}})
			}
			return cloudFixtureResponse([]any{})
		case prefix + "/zones/" + zone + "/dns_records":
			if request.URL.Query().Get("name") != "owner.fixture.example" {
				return nil, fmt.Errorf("Unexpected DNS lookup")
			}
			return cloudFixtureResponse([]any{})
		default:
			return nil, fmt.Errorf("Unexpected fixture URL: %s", request.URL.Path)
		}
	})}
	a := &desktopAgent{home: home, directory: directory}
	a.config, _ = parseDesktopConfig(nil, home)
	a.config.Cloudflared = "/fixture/cloudflared"
	a.managed.client = client
	body := json.RawMessage(fmt.Sprintf(`{"accountId":%q,"zoneId":%q,"subdomain":"Owner","email":"EXAMPLE@example.com","port":%d,"tunnelMode":"create"}`, account, zone, port))
	result, err := a.cloudPreview(t.Context(), body, false)
	if err != nil {
		t.Fatal(err)
	}
	if preview := result.(map[string]any); preview["hostname"] != "owner.fixture.example" || preview["id"] == "" {
		t.Fatalf("Unexpected preview: %#v", preview)
	}
	if receipt, err := a.readDeployment(); err != nil || receipt != nil {
		t.Fatalf("A preview must not create deployment state: %v %v", receipt, err)
	}
	conflict.Store(true)
	if _, err := a.cloudPreview(t.Context(), body, false); desktopSafeError(err).Status != 409 {
		t.Fatalf("A conflicting wildcard app should block preview: %v", err)
	}
	if a.managed.plan != nil {
		t.Fatal("An older preview must not remain actionable")
	}
}

func TestPasswordCloudSnapshotDoesNotCallAccessAPIs(t *testing.T) {
	const account, zone, token = "account-0001", "zone-0000001", "fixture_cloudflare_token"
	client := desktopCloud{token: token, transport: desktopCloudFixture(func(request *http.Request) (*http.Response, error) {
		if request.Method != http.MethodGet || request.Header.Get("Authorization") != "Bearer "+token {
			return nil, fmt.Errorf("unexpected request: %s %s", request.Method, request.URL.Path)
		}
		switch request.URL.Path {
		case "/client/v4/zones/" + zone:
			return cloudFixtureResponse(map[string]any{"name": "fixture.example", "account": map[string]string{"id": account}})
		case "/client/v4/zones/" + zone + "/dns_records":
			return cloudFixtureResponse([]any{})
		default:
			return nil, fmt.Errorf("password deployment called Zero Trust API: %s", request.URL.Path)
		}
	})}
	a := &desktopAgent{}
	input := desktopRemoteInput{AuthMode: "password", SessionDays: 7, AccountID: account, ZoneID: zone, Hostname: "owner.fixture.example", Port: 8898, TunnelMode: "create"}
	snapshot, err := a.cloudSnapshot(t.Context(), client, input, true)
	if err != nil {
		t.Fatal(err)
	}
	if snapshot.TeamDomain != "" || len(snapshot.Apps) != 0 {
		t.Fatalf("unexpected Access state in password snapshot: %#v", snapshot)
	}
}

func TestCloudRouteUsesOnlySelectedAuthenticationBoundary(t *testing.T) {
	passwordRoute := cloudRoute(desktopRemoteInput{AuthMode: "password", Hostname: "owner.fixture.example", Port: 8898}, "", "")
	if _, exists := cloudObject(passwordRoute["originRequest"])["access"]; exists {
		t.Fatalf("WebUI password route unexpectedly requires Access: %#v", passwordRoute)
	}
	accessRoute := cloudRoute(desktopRemoteInput{AuthMode: "cloudflare-access", Hostname: "owner.fixture.example", Port: 8898}, "fixture.cloudflareaccess.com", "fixture-audience")
	if cloudObject(cloudObject(accessRoute["originRequest"])["access"])["required"] != true {
		t.Fatalf("Access route lost its provider protection: %#v", accessRoute)
	}
}

func TestDesktopCloudRouteRecoveryPreservesForeignRoutes(t *testing.T) {
	input := desktopRemoteInput{AccountID: "account-0001", ZoneID: "zone-0000001", TunnelID: "tunnel-00001", Hostname: "owner.fixture.example", Email: "owner@fixture.example", Port: 8898}
	owned := cloudRoute(input, "fixture.cloudflareaccess.com", "fixture-audience")
	foreign := map[string]any{"hostname": "other.fixture.example", "service": "http://127.0.0.1:8453"}
	catchall := map[string]any{"service": "http_status:404"}
	config := map[string]any{"ingress": []any{owned, foreign, catchall}, "originRequest": map[string]any{"connectTimeout": "2s"}}
	writes := 0
	client := desktopCloud{token: "fixture_cloudflare_token", transport: desktopCloudFixture(func(request *http.Request) (*http.Response, error) {
		if request.Method == http.MethodPut {
			var update struct{ Config map[string]any }
			if err := json.NewDecoder(request.Body).Decode(&update); err != nil {
				return nil, err
			}
			config = update.Config
			writes++
		} else if request.Method != http.MethodGet {
			return nil, fmt.Errorf("Unexpected method: %s", request.Method)
		}
		return cloudFixtureResponse(map[string]any{"config": config})
	})}
	r := &desktopDeploymentReceipt{Input: input, Route: owned}
	if err := cloudChangeRoute(context.Background(), client, r, nil, owned); err != nil {
		t.Fatal(err)
	}
	if writes != 1 || !cloudSame(config["ingress"], []any{foreign, catchall}) || !cloudSame(config["originRequest"], map[string]any{"connectTimeout": "2s"}) {
		t.Fatalf("Recovery edited foreign settings: %#v", config)
	}
	edited := cloudClone(owned)
	edited["service"] = "http://127.0.0.1:9911"
	config["ingress"] = []any{edited, foreign, catchall}
	if err := cloudChangeRoute(context.Background(), client, r, nil, owned); desktopSafeError(err).Status != 409 || writes != 1 {
		t.Fatalf("An edited managed route should be retained: %v %d", err, writes)
	}
}
