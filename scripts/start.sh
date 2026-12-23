#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
docker compose version >/dev/null
random_port() {
    number=$(od -An -N 2 -tu2 /dev/urandom | tr -d " ")
    echo "$((20000 + number % 40000))"
}
first_run=false
if [ ! -e .env ]; then
    first_run=true
    umask 077
    tmp=$(mktemp .env.XXXXXXXX)
    trap 'rm -f "$tmp"' EXIT
    while IFS= read -r line; do
        case "$line" in
            QCB_PORT=) echo "QCB_PORT=$(random_port)"; continue ;;
            MYSQL_ROOT_PASSWORD=|MYSQL_PASSWORD=|S3_SECRET_KEY=|JWT_SECRET=|FILE_SIGN_SECRET=|MODEL_CONFIG_KEY=) bytes=32 ;;
            BOOTSTRAP_ADMIN_PASSWORD=|S3_ACCESS_KEY=) bytes=10 ;;
            *) printf '%s\n' "$line"; continue ;;
        esac
        value=$(od -An -v -N "$bytes" -tx1 /dev/urandom | tr -d ' \n')
        [ "${#value}" -eq "$((2 * bytes))" ] || exit 1
        printf '%s%s\n' "$line" "$value"
    done < .env.example > "$tmp"
    ln "$tmp" .env
    rm -f "$tmp"
    trap - EXIT
    echo '已生成 .env，请妥善保存，升级时继续使用。'
fi
port=$(sed -n 's/^QCB_PORT=//p' .env)
if ! echo "$port" | grep -Eq '^[1-9][0-9]{4}$' || [ "$port" -gt 65535 ]; then
    echo '请将 .env 中的 QCB_PORT 设置为 10000 至 65535 的可用端口。' >&2
    exit 1
fi
export QCB_PORT="$port"
docker compose build
tries=0
while ! result=$(docker compose up -d --wait --wait-timeout 180 2>&1); do
    if [ "$first_run" != true ] || [ "$tries" -ge 5 ] || ! echo "$result" | grep -Eiq 'port is already allocated|address already in use|ports are not available'; then
        echo "$result" >&2
        exit 1
    fi
    tries=$((tries + 1))
    QCB_PORT=$(random_port)
    tmp=$(mktemp .env.XXXXXXXX)
    sed "s/^QCB_PORT=.*/QCB_PORT=$QCB_PORT/" .env > "$tmp"
    mv "$tmp" .env
done
address=$(docker compose port web 80)
echo "清错本已启动 http://$address/"
echo '管理员初始账号和密码见 .env 中的 BOOTSTRAP_ADMIN_USERNAME 和 BOOTSTRAP_ADMIN_PASSWORD。'
