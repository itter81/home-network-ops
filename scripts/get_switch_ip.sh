#!/bin/bash
LOG_FILE="/var/log/switch_ip_update.log"
TEMPLATE="/etc/rsyslog.d/switch.conf.template"
CONFIG="/etc/rsyslog.d/switch.conf"

# 记录函数
log() {
    echo "$(date '+%F %T'): $*" >> "$LOG_FILE"
}

# 1. 解析当前 IP
SWITCH_IP=$(dig +short home.test.com A 2>/dev/null | grep -E '^[0-9]{1,3}(\.[0-9]{1,3}){3}$' | head -n1)

# 2. fallback 到旧配置中的 IP
if [ -z "$SWITCH_IP" ]; then
    SWITCH_IP=$(grep -oE '[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}' "$CONFIG" 2>/dev/null | head -n1)
fi

# 3. 最终兜底
SWITCH_IP=${SWITCH_IP:-"115.193.36.247"}

# 4. 检查模板是否存在
if [ ! -f "$TEMPLATE" ]; then
    log "ERROR: Template file $TEMPLATE not found!"
    exit 1
fi

# 5. 生成新配置内容
NEW_CONF=$(sed "s/%IP%/$SWITCH_IP/g" "$TEMPLATE")
if [ -z "$NEW_CONF" ]; then
    log "ERROR: Generated config is empty!"
    exit 1
fi

# 6. 检查是否需要更新（避免无意义重启）
CURRENT_CONF=$(cat "$CONFIG" 2>/dev/null || true)
if [ "$NEW_CONF" = "$CURRENT_CONF" ]; then
    log "INFO: IP unchanged ($SWITCH_IP), no action needed."
    exit 0
fi

# 7. 写入新配置
echo "$NEW_CONF" > "$CONFIG"
if [ $? -ne 0 ]; then
    log "ERROR: Failed to write $CONFIG"
    exit 1
fi

# 8. 重载 rsyslog（比 restart 更安全）
if systemctl reload rsyslog >/dev/null 2>&1; then
    log "SUCCESS: Updated IP to $SWITCH_IP and reloaded rsyslog."
else
    log "WARNING: Reload rsyslog failed, trying restart..."
    if systemctl restart rsyslog >/dev/null 2>&1; then
        log "SUCCESS: Restarted rsyslog after reload failure."
    else
        log "ERROR: Failed to restart rsyslog!"
        exit 1
    fi
fi
