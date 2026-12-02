#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    printf 'Usage: %s <test-ipv4>\nExample: %s 127.0.0.1\n' "$0" "$0" >&2
    exit 2
fi

test_ip=$1
if ! printf '%s\n' "$test_ip" | awk -F. '
    NF != 4 { exit 1 }
    {
        for (i = 1; i <= 4; i++) {
            if ($i !~ /^[0-9]+$/ || $i < 0 || $i > 255) exit 1
        }
    }
'; then
    printf 'Invalid IPv4 address: %s\n' "$test_ip" >&2
    exit 2
fi

if [ -z "${CONFIG_FILE:-}" ]; then
    if [ -r /opt/etc/cloudflare-ddns.conf ]; then
        CONFIG_FILE=/opt/etc/cloudflare-ddns.conf
    else
        CONFIG_FILE=/etc/cloudflare-ddns.conf
    fi
fi

if [ ! -r "$CONFIG_FILE" ]; then
    printf 'Cannot read config file: %s\n' "$CONFIG_FILE" >&2
    exit 1
fi

. "$CONFIG_FILE"

: "${CF_API_TOKEN:?Set CF_API_TOKEN in the config file}"
: "${CF_ZONE_ID:?Set CF_ZONE_ID in the config file}"
: "${CF_RECORD_ID:?Set CF_RECORD_ID in the config file}"
: "${CF_RECORD_NAME:?Set CF_RECORD_NAME in the config file}"
: "${CF_TTL:=1}"
: "${CF_PROXIED:=false}"

for command_name in curl jq awk; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        printf 'Required command not found: %s\n' "$command_name" >&2
        exit 1
    fi
done

api_url="https://api.cloudflare.com/client/v4/zones/$CF_ZONE_ID/dns_records/$CF_RECORD_ID"
payload=$(jq -cn \
    --arg name "$CF_RECORD_NAME" \
    --arg content "$test_ip" \
    --argjson ttl "$CF_TTL" \
    --argjson proxied "$CF_PROXIED" \
    '{type:"A", name:$name, content:$content, ttl:$ttl, proxied:$proxied}')

response=$(curl -fsS --connect-timeout 10 --max-time 30 \
    -X PUT \
    -H "Authorization: Bearer $CF_API_TOKEN" \
    -H 'Content-Type: application/json' \
    --data "$payload" \
    "$api_url") || {
    printf 'Cloudflare API request failed. If Proxy is enabled, it may reject loopback or private test IPs.\n' >&2
    exit 1
}

if ! printf '%s' "$response" |
    jq -e --arg ip "$test_ip" '.success == true and .result.content == $ip' >/dev/null; then
    printf 'Cloudflare did not confirm the requested test address:\n' >&2
    printf '%s' "$response" | jq -c '.errors // .' >&2
    exit 1
fi

printf 'Cloudflare A record %s updated to test address %s.\n' "$CF_RECORD_NAME" "$test_ip"
printf 'The regular DDNS service may replace it with the current public IP on its next check.\n'
