#!/bin/sh
set -eu

case "$#" in
    0) confirm=yes ;;
    1)
        if [ "$1" != --yes ]; then
            printf 'Usage: %s [--yes]\n' "$0" >&2
            exit 2
        fi
        confirm=no
        ;;
    *)
        printf 'Usage: %s [--yes]\n' "$0" >&2
        exit 2
        ;;
esac

if [ "$(id -u)" -ne 0 ]; then
    printf 'Запустите удаление от root.\n' >&2
    exit 1
fi

if [ "$confirm" = yes ]; then
    printf 'Будут остановлены службы Cloudflare DDNS и удалены установленные скрипты, конфигурация с API-токеном и журнал.\n'
    printf 'Файлы проекта в текущем каталоге останутся нетронутыми.\n'
    printf 'Продолжить? [y/N]: '
    if ! IFS= read -r answer; then
        printf '\nНе удалось прочитать подтверждение.\n' >&2
        exit 1
    fi
    case "$answer" in
        y|Y|yes|YES|Yes) ;;
        *)
            printf 'Удаление отменено.\n'
            exit 0
            ;;
    esac
fi

PATH=/opt/sbin:/opt/bin:$PATH
export PATH

OPENWRT_SERVICE=/etc/init.d/cloudflare-ddns
ENTWARE_SERVICE=/opt/etc/init.d/S99cloudflare-ddns

if [ -x "$OPENWRT_SERVICE" ]; then
    "$OPENWRT_SERVICE" stop
    "$OPENWRT_SERVICE" disable
fi

if [ -x "$ENTWARE_SERVICE" ]; then
    "$ENTWARE_SERVICE" stop
fi

remove_file() {
    file_path=$1
    if [ -e "$file_path" ] || [ -L "$file_path" ]; then
        if ! rm -f "$file_path"; then
            printf 'Не удалось удалить: %s\n' "$file_path" >&2
            return 1
        fi
        printf 'Удален: %s\n' "$file_path"
    fi
}

for file_path in \
    /usr/bin/cloudflare-ddns.sh \
    /usr/bin/cloudflare-ddns-test-ip.sh \
    /usr/local/bin/cloudflare-ddns.sh \
    /usr/local/bin/cloudflare-ddns-test-ip.sh \
    /etc/cloudflare-ddns.conf \
    /etc/init.d/cloudflare-ddns \
    /opt/bin/cloudflare-ddns.sh \
    /opt/bin/cloudflare-ddns-test-ip.sh \
    /opt/etc/cloudflare-ddns.conf \
    /opt/etc/init.d/S99cloudflare-ddns \
    /opt/var/run/cloudflare-ddns.pid \
    /opt/var/log/cloudflare-ddns.log; do
    remove_file "$file_path"
done

printf 'Cloudflare DDNS удален. Каталоги и файлы проекта не удалялись.\n'
