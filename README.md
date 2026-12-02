# Cloudflare DDNS для Keenetic и OpenWrt

Набор POSIX shell-скриптов для обновления DNS A-записи Cloudflare при изменении
внешнего IPv4-адреса роутера. Проверка выполняется каждые 300 секунд; первая
проверка начинается сразу после запуска. Поддерживаются OpenWrt/procd и
Entware (`/opt`, `rc.unslung`).

## Требования

- POSIX shell / BusyBox `ash`;
- `curl`, `jq` и `awk`;
- API-токен Cloudflare с правом **Zone / DNS / Edit**, ограниченный нужной зоной.

Установите `curl` и `jq` через пакетный менеджер устройства, если их еще нет
(например, `opkg update && opkg install curl jq`).

## Установка и настройка

Скопируйте файлы проекта в одну папку на роутере и запустите установщик от root:

```sh
chmod +x install.sh
./install.sh
```

Файлы shell должны иметь окончания строк LF (Unix), а не CRLF (Windows).
В репозитории это зафиксировано в `.gitattributes`; при CRLF роутер может не
найти интерпретатор из строки shebang и показать `not found`.

Установщик выбирает доступный механизм автоматически: OpenWrt с доступной для
записи overlay или Entware в `/opt` (с `/opt/etc/init.d/rc.unslung`). Если оба
системных раздела только для чтения, сначала подключите Entware к `/opt`.

Во время установки конфигуратор запросит API Token, Zone ID и полное имя
существующей DNS A-записи. ID записи он найдет автоматически через Cloudflare
API; в зоне должна быть ровно одна A-запись с этим именем. Конфигуратор покажет,
где найти запрашиваемые значения. Токен вводится без отображения в терминале.
Также можно выбрать, использовать ли Cloudflare Proxy. Конфигурация сохраняется в
`/etc/cloudflare-ddns.conf` (OpenWrt) или `/opt/etc/cloudflare-ddns.conf`
(Entware) с правами `600`. Если конфигурация уже настроена, установщик
сохранит ее и не будет повторно запрашивать значения.

Не добавляйте файл конфигурации с токеном в Git. `.gitignore` исключает локальные
файлы `cloudflare-ddns.conf*` из новых коммитов.

Значение `CF_PROXIED` должно отражать желаемый режим записи (`true` или
`false`): скрипт передает это значение в Cloudflare при обновлении. TTL `1`
означает автоматический TTL Cloudflare.

## Автозапуск через init.d

В OpenWrt установщик регистрирует службу в procd. Управление:

```sh
/etc/init.d/cloudflare-ddns enable
/etc/init.d/cloudflare-ddns start
```

В Entware установщик добавляет `/opt/etc/init.d/S99cloudflare-ddns`; он
запускается `rc.unslung` при старте Entware:

```sh
/opt/etc/init.d/S99cloudflare-ddns start
/opt/etc/init.d/S99cloudflare-ddns stop
tail -f /opt/var/log/cloudflare-ddns.log
```

Для автозапуска Entware должен запускать `/opt/etc/init.d/rc.unslung` при
загрузке роутера. При временной недоступности сети или Cloudflare скрипт
повторяет попытку через `CHECK_INTERVAL`.

## Проверка обновления

Чтобы проверить запись без ожидания изменения внешнего IP, сначала остановите
DDNS-службу, затем задайте тестовый IPv4:

```sh
# OpenWrt
/etc/init.d/cloudflare-ddns stop
/usr/bin/cloudflare-ddns-test-ip.sh 127.0.0.1

# Entware
/opt/etc/init.d/S99cloudflare-ddns stop
/opt/bin/cloudflare-ddns-test-ip.sh 127.0.0.1
```

Скрипт отправит этот адрес в Cloudflare и проверит ответ API. Это изменяет
реальную DNS-запись; запуск DDNS-службы снова вернет актуальный внешний IP.
Для loopback/private тестовых адресов запись должна быть в режиме DNS only
(`CF_PROXIED=false`), иначе Cloudflare может отклонить обновление.

## Удаление

Запустите установщик удаления от root и подтвердите операцию:

```sh
chmod +x uninstall.sh
./uninstall.sh
```

Он останавливает и отключает службу, удаляет установленные скрипты,
конфигурацию с API-токеном и журнал. Исходные файлы проекта не удаляются.
Для запуска без интерактивного подтверждения используйте `./uninstall.sh --yes`.

## Лицензия

Лицензия проекта пока не выбрана. Перед публикацией добавьте файл `LICENSE`
с подходящей лицензией; без него пользователям не предоставляется явное право
повторно использовать код.
