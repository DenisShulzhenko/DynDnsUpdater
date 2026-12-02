#!/bin/sh
set -eu

CONFIG_FILE=${CONFIG_FILE:-/etc/cloudflare-ddns.conf}

if [ ! -r "$CONFIG_FILE" ]; then
    printf 'Cannot read config file: %s\n' "$CONFIG_FILE" >&2
    exit 1
fi

# The config file contains shell variable assignments.
. "$CONFIG_FILE"

: "${CF_API_TOKEN:?Set CF_API_TOKEN in the config file}"
: "${CF_ZONE_ID:?Set CF_ZONE_ID in the config file}"
: "${CF_RECORD_ID:?Set CF_RECORD_ID in the config file}"
: "${CF_RECORD_NAME:?Set CF_RECORD_NAME in the config file}"
: "${CF_TTL:=1}"
: "${CF_PROXIED:=false}"
: "${CHECK_INTERVAL:=300}"
: "${IP_CHECK_URL:=https://api.ipify.org}"

case "$CHECK_INTERVAL" in
    ''|*[!0-9]*)
        printf 'CHECK_INTERVAL must be a positive integer\n' >&2
        exit 1
        ;;
esac
if [ "$CHECK_INTERVAL" -eq 0 ]; then
    printf 'CHECK_INTERVAL must be a positive integer\n' >&2
    exit 1
fi

case "$CF_TTL" in
    ''|*[!0-9]*)
        printf 'CF_TTL must be 1 (automatic) or an integer from 60 to 86400\n' >&2
        exit 1
        ;;
esac
if [ "$CF_TTL" -ne 1 ] && { [ "$CF_TTL" -lt 60 ] || [ "$CF_TTL" -gt 86400 ]; }; then
    printf 'CF_TTL must be 1 (automatic) or an integer from 60 to 86400\n' >&2
    exit 1
fi

case "$CF_PROXIED" in
    true|false) ;;
    *)
        printf 'CF_PROXIED must be true or false\n' >&2
        exit 1
        ;;
esac

for command_name in curl jq awk; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        printf 'Required command not found: %s\n' "$command_name" >&2
        exit 1
    fi
done

API_URL="https://api.cloudflare.com/client/v4/zones/$CF_ZONE_ID/dns_records/$CF_RECORD_ID"

cloudflare_request() {
    request_method=$1
    request_url=$2
    request_data=${3-}

    if [ "$request_method" = GET ]; then
        curl -fsS --connect-timeout 10 --max-time 30 \
            -H "Authorization: Bearer $CF_API_TOKEN" \
            -H 'Content-Type: application/json' \
            "$request_url"
    else
        curl -fsS --connect-timeout 10 --max-time 30 \
            -X "$request_method" \
            -H "Authorization: Bearer $CF_API_TOKEN" \
            -H 'Content-Type: application/json' \
            --data "$request_data" \
            "$request_url"
    fi
}

check_api_success() {
    if ! printf '%s' "$1" | jq -e '.success == true' >/dev/null; then
        printf 'Cloudflare API request failed:\n' >&2
        printf '%s' "$1" | jq -c '.errors // .' >&2
        return 1
    fi
}

get_record_ip() {
    response=$(cloudflare_request GET "$API_URL")
    check_api_success "$response"
    printf '%s' "$response" | jq -er '.result | select(.type == "A") | .content'
}

get_public_ip() {
    ip=$(curl -fsS --connect-timeout 10 --max-time 30 "$IP_CHECK_URL") || return 1

    if ! printf '%s\n' "$ip" | awk -F. '
        NF != 4 { exit 1 }
        {
            for (i = 1; i <= 4; i++) {
                if ($i !~ /^[0-9]+$/ || $i < 0 || $i > 255) exit 1
            }
        }
    '; then
        printf 'IP check returned an invalid IPv4 address: %s\n' "$ip" >&2
        return 1
    fi

    printf '%s' "$ip"
}

update_record() {
    ip=$1
    payload=$(jq -cn \
        --arg name "$CF_RECORD_NAME" \
        --arg content "$ip" \
        --argjson ttl "$CF_TTL" \
        --argjson proxied "$CF_PROXIED" \
        '{type:"A", name:$name, content:$content, ttl:$ttl, proxied:$proxied}')
    response=$(cloudflare_request PUT "$API_URL" "$payload")
    check_api_success "$response"
}

last_ip=''
printf 'Cloudflare DDNS started\n'

while :; do
    if [ -z "$last_ip" ]; then
        if last_ip=$(get_record_ip); then
            printf 'Current Cloudflare DNS address is %s\n' "$last_ip"
        else
            printf 'Could not read the Cloudflare DNS record; will retry after %s seconds\n' "$CHECK_INTERVAL" >&2
            sleep "$CHECK_INTERVAL"
            continue
        fi
    fi

    if current_ip=$(get_public_ip); then
        if [ "$current_ip" != "$last_ip" ]; then
            printf 'Public IP changed: %s -> %s\n' "$last_ip" "$current_ip"
            if update_record "$current_ip"; then
                last_ip=$current_ip
                printf 'Cloudflare DNS record updated to %s\n' "$last_ip"
            else
                printf 'Update failed; will retry after %s seconds\n' "$CHECK_INTERVAL" >&2
            fi
        fi
    else
        printf 'Could not determine public IPv4; will retry after %s seconds\n' "$CHECK_INTERVAL" >&2
    fi

    sleep "$CHECK_INTERVAL"
done
