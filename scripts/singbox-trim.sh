#!/usr/bin/env bash
# 精简 sing-box 源码（面向 sing-box 1.14.x include/registry.go 7 参数 box.Context 签名）：
# 仅保留 K2P 路由器透明代理客户端必需协议与子命令
# 保留特性标签（见 k2p_a1_lite.config）：with_quic（仅注册 hysteria2）、with_utls（AnyTLS / VLESS Reality）
# 保留入站：redirect / tproxy / direct / socks / http / mixed
# 保留出站：anytls / hysteria2 / vless / trojan / vmess / shadowsocks / socks / http / direct / block / selector / urltest
# 保留 DNS：tcp / udp / tls / https / hosts / local / fakeip
# 保留 CLI：run / check / version
# 移除协议/传输：tun / ssh / tor / snell / shadowtls / naive / bridge / openconnect / openvpn / hysteria (v1) / tuic / DoQ & DoH3 (dns/transport/quic, h3) / 服务端入站
# 移除 CLI：api / geoip / geosite / tools / schema / generate / rule-set / format / merge / generate_completions
set -euo pipefail

SB_DIR="${1:?Usage: singbox-trim.sh <sing-box-source-dir>}"

for req in "$SB_DIR/include/registry.go" "$SB_DIR/include/quic.go"; do
    if [ ! -f "$req" ]; then
        echo "ERROR: $req not found; upstream sing-box layout changed, aborting trim."
        exit 1
    fi
done

if [ ! -d "$SB_DIR/cmd/sing-box" ]; then
    echo "ERROR: $SB_DIR/cmd/sing-box not found; upstream sing-box layout changed, aborting trim."
    exit 1
fi

if [ ! -f "$SB_DIR/include/quic_stub.go" ]; then
    echo "WARN: $SB_DIR/include/quic_stub.go not found; disabling with_quic may fail to compile."
fi

cat > "$SB_DIR/include/registry.go" <<'EOF'
package include

import (
	"context"

	"github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter/certificate"
	"github.com/sagernet/sing-box/adapter/endpoint"
	"github.com/sagernet/sing-box/adapter/inbound"
	"github.com/sagernet/sing-box/adapter/outbound"
	"github.com/sagernet/sing-box/adapter/service"
	"github.com/sagernet/sing-box/dns"
	"github.com/sagernet/sing-box/dns/transport"
	"github.com/sagernet/sing-box/dns/transport/fakeip"
	"github.com/sagernet/sing-box/dns/transport/hosts"
	"github.com/sagernet/sing-box/dns/transport/local"
	"github.com/sagernet/sing-box/protocol/anytls"
	"github.com/sagernet/sing-box/protocol/block"
	"github.com/sagernet/sing-box/protocol/direct"
	"github.com/sagernet/sing-box/protocol/group"
	"github.com/sagernet/sing-box/protocol/http"
	"github.com/sagernet/sing-box/protocol/mixed"
	"github.com/sagernet/sing-box/protocol/redirect"
	"github.com/sagernet/sing-box/protocol/shadowsocks"
	"github.com/sagernet/sing-box/protocol/socks"
	"github.com/sagernet/sing-box/protocol/trojan"
	"github.com/sagernet/sing-box/protocol/vless"
	"github.com/sagernet/sing-box/protocol/vmess"
)

func Context(ctx context.Context) context.Context {
	return box.Context(ctx, InboundRegistry(), OutboundRegistry(), EndpointRegistry(), DNSTransportRegistry(), ServiceRegistry(), CertificateProviderRegistry())
}

func InboundRegistry() *inbound.Registry {
	registry := inbound.NewRegistry()

	redirect.RegisterRedirect(registry)
	redirect.RegisterTProxy(registry)
	direct.RegisterInbound(registry)

	socks.RegisterInbound(registry)
	http.RegisterInbound(registry)
	mixed.RegisterInbound(registry)

	return registry
}

func OutboundRegistry() *outbound.Registry {
	registry := outbound.NewRegistry()

	direct.RegisterOutbound(registry)
	block.RegisterOutbound(registry)

	group.RegisterSelector(registry)
	group.RegisterURLTest(registry)

	socks.RegisterOutbound(registry)
	http.RegisterOutbound(registry)
	shadowsocks.RegisterOutbound(registry)
	vmess.RegisterOutbound(registry)
	trojan.RegisterOutbound(registry)
	vless.RegisterOutbound(registry)
	anytls.RegisterOutbound(registry)

	registerQUICOutbounds(registry)

	return registry
}

func EndpointRegistry() *endpoint.Registry {
	return endpoint.NewRegistry()
}

func DNSTransportRegistry() *dns.TransportRegistry {
	registry := dns.NewTransportRegistry()

	transport.RegisterTCP(registry)
	transport.RegisterUDP(registry)
	transport.RegisterTLS(registry)
	transport.RegisterHTTPS(registry)
	hosts.RegisterTransport(registry)
	local.RegisterTransport(registry)
	fakeip.RegisterTransport(registry)

	return registry
}

func ServiceRegistry() *service.Registry {
	return service.NewRegistry()
}

func CertificateProviderRegistry() *certificate.Registry {
	return certificate.NewRegistry()
}
EOF

cat > "$SB_DIR/include/quic.go" <<'EOF'
//go:build with_quic

package include

import (
	"github.com/sagernet/sing-box/adapter/outbound"
	"github.com/sagernet/sing-box/protocol/hysteria2"
)

func registerQUICOutbounds(registry *outbound.Registry) {
	hysteria2.RegisterOutbound(registry)
}
EOF

if [ -d "$SB_DIR/cmd/sing-box" ]; then
    (
        cd "$SB_DIR/cmd/sing-box"
        rm -f cmd_api*.go cmd_geoip*.go cmd_geosite*.go cmd_tools*.go cmd_schema*.go cmd_generate*.go cmd_rule_set*.go cmd_format*.go cmd_merge*.go generate_completions.go
    )
fi

echo "==> [singbox-trim] Trimmed $SB_DIR successfully."
