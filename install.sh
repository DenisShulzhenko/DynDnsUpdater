#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd "$(dirname "$0")" && pwd)
CONFIG_TMP=''
CONFIG_TMP_CREATED=0
ECHO_DISABLED=0

can_write_dir() {
    probe_file=$1/.cloudflare-ddns-write-test.$$
    if (umask 077; set -C; : > "$probe_file") 2>/dev/null; then
        rm -f "$probe_file"
        return 0
    fi
    return 1
}

restore_terminal() {
    if [ "$ECHO_DISABLED" -eq 1 ]; then
        stty echo 2>/dev/null || true
        ECHO_DISABLED=0
    fi
}

cleanup() {
    restore_terminal
    if [ "$CONFIG_TMP_CREATED" -eq 1 ]; then
        rm -f "$CONFIG_TMP"
    fi
}

write_config_value() {
    config_key=$1
    config_value=$2
    printf "%s='" "$config_key" >> "$CONFIG_TMP"
    printf '%s' "$config_value" | sed "s/'/'\\\\''/g" >> "$CONFIG_TMP"
    printf "'\n" >> "$CONFIG_TMP"
}

lookup_record_id() {
    api_url="https://api.cloudflare.com/client/v4/zones/$CF_ZONE_ID/dns_records"
    response=$(curl -fsS --connect-timeout 10 --max-time 30 \
        -G \
        -H "Authorization: Bearer $CF_API_TOKEN" \
        -H 'Content-Type: application/json' \
        --data-urlencode 'type=A' \
        --data-urlencode "name=$CF_RECORD_NAME" \
        "$api_url") || {
        printf 'Cloudflare API request failed while searching for the A record.\n' >&2
        return 1
    }

    if ! printf '%s' "$response" | jq -e '.success == true' >/dev/null; then
        printf 'Cloudflare API returned an error while searching for the A record:\n' >&2
        printf '%s' "$response" | jq -c '.errors // .' >&2
        return 1
    fi

    match_count=$(printf '%s' "$response" |
        jq -r --arg name "$CF_RECORD_NAME" \
            '[.result[]? | select(.type == "A" and .name == $name)] | length') || return 1
    case "$match_count" in
        0)
            printf 'A record "%s" was not found in this zone.\n' "$CF_RECORD_NAME" >&2
            return 1
            ;;
        1)
            record_id=$(printf '%s' "$response" |
                jq -er --arg name "$CF_RECORD_NAME" \
                    '.result[] | select(.type == "A" and .name == $name) | .id') || return 1
            printf '%s' "$record_id"
            ;;
        *)
            printf 'Found %s A records named "%s"; automatic selection requires exactly one matching record.\n' \
                "$match_count" "$CF_RECORD_NAME" >&2
            return 1
            ;;
    esac
}

trap cleanup 0
trap 'exit 1' HUP INT TERM

if [ "$(id -u)" -ne 0 ]; then
    printf 'Запустите установщик от root.\n' >&2
    exit 1
fi

for source_file in cloudflare-ddns.sh cloudflare-ddns.init cloudflare-ddns-test-ip.sh; do
    if [ ! -f "$SCRIPT_DIR/$source_file" ]; then
        printf 'Не найден обязательный файл: %s\n' "$SCRIPT_DIR/$source_file" >&2
        exit 1
    fi
done

if [ -f /etc/rc.common ] &&
    can_write_dir /usr/bin &&
    can_write_dir /etc &&
    can_write_dir /etc/init.d; then
    INSTALL_MODE=openwrt
    DDNS_SCRIPT=/usr/bin/cloudflare-ddns.sh
    INIT_SCRIPT=/etc/init.d/cloudflare-ddns
    INIT_SOURCE=cloudflare-ddns.init
    CONFIG_FILE=/etc/cloudflare-ddns.conf
    mkdir -p /usr/bin /etc/init.d
elif [ -f /opt/etc/init.d/rc.unslung ] && can_write_dir /opt; then
    INSTALL_MODE=entware
    PATH=/opt/sbin:/opt/bin:$PATH
    export PATH
    DDNS_SCRIPT=/opt/bin/cloudflare-ddns.sh
    INIT_SCRIPT=/opt/etc/init.d/S99cloudflare-ddns
    INIT_SOURCE=cloudflare-ddns.entware.init
    CONFIG_FILE=/opt/etc/cloudflare-ddns.conf
    mkdir -p /opt/bin /opt/etc/init.d /opt/var/run /opt/var/log
else
    printf 'Не найден поддерживаемый доступный для записи каталог автозапуска.\n' >&2
    printf 'Для Keenetic установите/подключите Entware в /opt; для OpenWrt нужна доступная для записи системная overlay.\n' >&2
    exit 1
fi

for command_name in curl jq awk; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        printf 'Не найдена команда %s. Установите curl, jq и awk в выбранной среде и повторите установку.\n' \
            "$command_name" >&2
        exit 1
    fi
done

CONFIG_TMP=$(dirname "$CONFIG_FILE")/.cloudflare-ddns.conf.$$

if [ ! -f "$SCRIPT_DIR/$INIT_SOURCE" ]; then
    printf 'Не найден файл службы для режима %s: %s\n' "$INSTALL_MODE" "$SCRIPT_DIR/$INIT_SOURCE" >&2
    exit 1
fi

cp "$SCRIPT_DIR/cloudflare-ddns.sh" "$DDNS_SCRIPT"
chmod 700 "$DDNS_SCRIPT"
cp "$SCRIPT_DIR/cloudflare-ddns-test-ip.sh" "$(dirname "$DDNS_SCRIPT")/cloudflare-ddns-test-ip.sh"
chmod 700 "$(dirname "$DDNS_SCRIPT")/cloudflare-ddns-test-ip.sh"
cp "$SCRIPT_DIR/$INIT_SOURCE" "$INIT_SCRIPT"
chmod 755 "$INIT_SCRIPT"

needs_configuration=0
if [ ! -e "$CONFIG_FILE" ] ||
    grep -Eq 'replace-with-api-token|replace-with-zone-id|replace-with-dns-record-id' "$CONFIG_FILE" ||
    grep -Fq "CF_RECORD_NAME='home.example.com'" "$CONFIG_FILE"; then
    needs_configuration=1
fi

if [ "$needs_configuration" -eq 1 ]; then
    if [ ! -t 0 ]; then
        printf 'Для настройки нужен интерактивный терминал. Запустите установщик из консоли роутера или интерактивной SSH-сессии.\n' >&2
        exit 1
    fi

    printf '\nНастройка Cloudflare DDNS\n'
    printf 'При вводе API-токена символы не будут отображаться.\n\n'

    printf 'API-токен\n'
    printf '  Где взять: Cloudflare Dashboard > My Profile > API Tokens > Create Token.\n'
    printf '  Выдайте права Zone / DNS / Edit и ограничьте токен нужной зоной.\n'
    printf 'API-токен: ' >&2
    if ! stty -echo; then
        printf '\nНе удалось отключить отображение символов для API-токена.\n' >&2
        exit 1
    fi
    ECHO_DISABLED=1
    if ! IFS= read -r CF_API_TOKEN; then
        printf '\nНе удалось прочитать API-токен.\n' >&2
        exit 1
    fi
    restore_terminal
    printf '\n'
    if [ -z "$CF_API_TOKEN" ]; then
        printf 'API-токен не может быть пустым.\n' >&2
        exit 1
    fi

    printf '\nZone ID\n'
    printf '  Где взять: откройте нужный сайт в Cloudflare > Overview; Zone ID указан в блоке API справа.\n'
    printf 'Zone ID: ' >&2
    if ! IFS= read -r CF_ZONE_ID || [ -z "$CF_ZONE_ID" ]; then
        printf 'Zone ID не может быть пустым.\n' >&2
        exit 1
    fi

    printf '\nИмя DNS-записи (полное имя, например home.example.com)\n'
    printf '  Где взять: Cloudflare > нужный сайт > DNS > Records; используйте имя существующей A-записи.\n'
    printf 'Имя DNS-записи: ' >&2
    if ! IFS= read -r CF_RECORD_NAME || [ -z "$CF_RECORD_NAME" ]; then
        printf 'Имя DNS-записи не может быть пустым.\n' >&2
        exit 1
    fi

    printf '\nПоиск A-записи в Cloudflare\n'
    printf 'ID будет найден автоматически по Zone ID и имени DNS-записи.\n'
    if ! CF_RECORD_ID=$(lookup_record_id); then
        exit 1
    fi
    printf 'Найдена запись %s (ID: %s).\n' "$CF_RECORD_NAME" "$CF_RECORD_ID"

    printf '\nИспользовать Cloudflare Proxy (оранжевое облако)? [y/N]: ' >&2
    if ! IFS= read -r proxy_answer; then
        printf 'Не удалось прочитать настройку Proxy.\n' >&2
        exit 1
    fi
    case "$proxy_answer" in
        y|Y|yes|YES|Yes) CF_PROXIED=true ;;
        ''|n|N|no|NO|No) CF_PROXIED=false ;;
        *)
            printf 'Введите y или n.\n' >&2
            exit 1
            ;;
    esac

    umask 077
    if ! (set -C; : > "$CONFIG_TMP"); then
        printf 'Не удалось создать временный файл конфигурации: %s\n' "$CONFIG_TMP" >&2
        exit 1
    fi
    CONFIG_TMP_CREATED=1
    write_config_value CF_API_TOKEN "$CF_API_TOKEN"
    write_config_value CF_ZONE_ID "$CF_ZONE_ID"
    write_config_value CF_RECORD_ID "$CF_RECORD_ID"
    write_config_value CF_RECORD_NAME "$CF_RECORD_NAME"
    printf 'CF_TTL=1\n' >> "$CONFIG_TMP"
    write_config_value CF_PROXIED "$CF_PROXIED"
    printf 'CHECK_INTERVAL=300\n' >> "$CONFIG_TMP"
    write_config_value IP_CHECK_URL 'https://api.ipify.org'
    chmod 600 "$CONFIG_TMP"
    mv "$CONFIG_TMP" "$CONFIG_FILE"
    CONFIG_TMP_CREATED=0
    printf '\nКонфигурация сохранена в %s.\n' "$CONFIG_FILE"
else
    chmod 600 "$CONFIG_FILE"
fi

if [ "$INSTALL_MODE" = openwrt ]; then
    "$INIT_SCRIPT" enable
    "$INIT_SCRIPT" restart
else
    "$INIT_SCRIPT" start
fi
printf 'Cloudflare DDNS установлен и запущен (%s).\n' "$INSTALL_MODE"
