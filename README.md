# home-network-ops

家庭网络设备日志采集方案：将家里的 H3C POE 交换机的 syslog 实时传输到阿里云服务器并持久化存储。

适合家庭实验室、SOHO 网络场景，有一定 Linux 基础即可部署。

---

## 架构说明

```
家里的 H3C 交换机
    │
    │  syslog (UDP)
    │  发送到阿里云公网IP:51140
    ▼
阿里云 ECS（rsyslog）
    │
    ├─ get_switch_ip.sh（每5分钟）
    │   dig home.test.com → 获取家里当前公网IP
    │   → 自动更新 switch.conf 白名单
    │
    ├─ switch.conf（IP白名单过滤）
    │   只接收来自家里公网IP的 local7 日志
    │   其他来源全部丢弃
    │
    └─ /data/logs/home/sw/poe/h3c-poe-switch.log
        每天轮转，保留300天，自动压缩
```

---

## 为什么需要脚本动态更新 IP

家庭宽带的公网 IP 不是固定的，随时可能变化。

解决方案：
1. 在路由器上配置 DDNS，将动态 IP 绑定到一个固定域名（本例用 `home.test.com`）
2. 阿里云服务器每5分钟 `dig` 这个域名，获取当前家里的公网 IP
3. 自动更新 rsyslog 白名单配置，IP 变了立即生效

这样不管家里 IP 怎么变，日志采集链路始终正常，日志文件路径也始终固定。

---

## 目录结构

```
home-network-ops/
├── README.md
├── rsyslog/
│   ├── switch.conf.template     # rsyslog 配置模板，%IP% 由脚本自动替换
│   └── switch.conf.example      # 脱敏示例，供参考
├── logrotate/
│   └── h3c-poe-switch           # 日志轮转配置
└── scripts/
    └── get_switch_ip.sh         # IP 动态更新脚本
```

---

## 前置条件

| 条件 | 说明 |
|------|------|
| 阿里云 ECS | 已安装 rsyslog，有公网 IP |
| 家用路由器 | 支持 DDNS，已绑定域名 |
| H3C 交换机 | 支持 syslog 外发配置 |
| 阿里云安全组 | 放行 UDP 51140 入方向 |

---

## 部署步骤

### 第一步：阿里云安全组放行端口

登录阿里云控制台 → ECS → 安全组 → 入方向规则，添加：

```
协议：UDP
端口：51140
来源：0.0.0.0/0
```

> 用非标准端口（非514）可以减少互联网扫描器的干扰。

---

### 第二步：服务器安装 rsyslog

```bash
apt update && apt install -y rsyslog bind9-utils
```

> `bind9-utils` 提供 `dig` 命令，脚本依赖它解析域名。

---

### 第三步：修改 rsyslog 监听端口

编辑 `/etc/rsyslog.conf`，找到 UDP 监听配置，修改为非标准端口：

```
module(load="imudp")
input(type="imudp" port="51140")
```

---

### 第四步：部署 rsyslog 配置模板

```bash
# 创建日志目录
mkdir -p /data/logs/home/sw/poe

# 复制模板文件
cp rsyslog/switch.conf.template /etc/rsyslog.d/switch.conf.template
```

模板内容（`%IP%` 由脚本自动替换为实际 IP）：

```
local7.* {
    :fromhost-ip,isequal,"%IP%" /data/logs/home/sw/poe/h3c-poe-switch.log
    & ~
}
```

> `& ~` 表示匹配后停止处理，防止日志被其他规则重复写入。

---

### 第五步：部署 IP 动态更新脚本

```bash
# 复制脚本
cp scripts/get_switch_ip.sh /usr/local/bin/get_switch_ip.sh
chmod +x /usr/local/bin/get_switch_ip.sh
```

**修改脚本中的以下内容**：

```bash
# 第3步的兜底 IP，改为你家里实际的公网 IP
SWITCH_IP=${SWITCH_IP:-"115.193.36.247"}
```

手动运行一次确认正常：

```bash
bash /usr/local/bin/get_switch_ip.sh
cat /var/log/switch_ip_update.log
```

正常输出示例：
```
2026-05-27 21:00:01: SUCCESS: Updated IP to 183.158.179.43 and reloaded rsyslog.
```

添加 cron 定时任务：

```bash
crontab -e
```

添加以下内容：

```
*/5 * * * * /usr/local/bin/get_switch_ip.sh >/dev/null 2>&1
```

---

### 第六步：部署日志轮转配置

```bash
cp logrotate/h3c-poe-switch /etc/logrotate.d/h3c-poe-switch
```

验证配置无误：

```bash
logrotate --debug /etc/logrotate.d/h3c-poe-switch
```

无报错即可，每天凌晨自动轮转，保留300天。

---

### 第七步：配置 H3C 交换机 syslog 外发

登录交换机，进入配置模式：

```
# 开启信息中心
info-center enable

# 设置日志级别和facility
info-center source default channel loghost log level informational

# 配置 syslog 服务器地址和端口
info-center loghost <阿里云公网IP> facility local7 port 51140

#示例，我的H3C的POE
#
 info-center loghost source Vlan-interface99
 info-center loghost you-ip port 51140
 undo info-center logfile enable
#
```

> `facility local7` 要和 `switch.conf` 里的 `local7.*` 对应。

---

### 第八步：验证日志采集

在阿里云服务器上实时查看日志：

```bash
tail -f /data/logs/home/sw/poe/h3c-poe-switch.log
root@a-li-yun:/data/logs# tail -f    /data/logs/home/sw/poe/h3c-poe-switch.log 
May 27 21:06:24 2026 Home_Poe %%10SC/6/SC_AAA_SUCCESS(l): -DevIP=192.168.99.3-AAAType=AUTHEN-AAAScheme= local-Service=login-UserName=admin@system; AAA is successful.
May 27 21:06:24 2026 Home_Poe %%10SC/6/SC_AAA_LAUNCH(l): -DevIP=192.168.99.3-AAAType=AUTHOR-AAAScheme= local-Service=login-UserName=admin@system; AAA launched.
May 27 21:06:24 2026 Home_Poe %%10SC/6/SC_AAA_SUCCESS(l): -DevIP=192.168.99.3-AAAType=AUTHOR-AAAScheme= local-Service=login-UserName=admin@system; AAA is successful.
May 27 21:06:24 2026 Home_Poe %%10SC/6/SC_AAA_LAUNCH(l): -DevIP=192.168.99.3-AAAType=ACCOUNT-AAAScheme= local-Service=login-UserName=admin@system; AAA launched.
May 27 21:06:24 2026 Home_Poe %%10SC/6/SC_AAA_SUCCESS(l): -DevIP=192.168.99.3-AAAType=ACCOUNT-AAAScheme= local-Service=login-UserName=admin@system; AAA is successful.
May 27 21:06:24 2026 Home_Poe %%10SSH/6/SSH_LOGIN(l): -DevIP=192.168.99.3; STEL user admin (IP: 192.168.99.1) logged in successfully.
May 27 21:06:24 2026 Home_Poe %%10SHELL/4/LOGIN(t): -DevIP=192.168.99.3;   Trap 1.3.6.1.4.1.25506.2.2.1.1.3.0.1<hh3cLogIn>:admin login from VTY
May 27 21:06:24 2026 Home_Poe %%10SHELL/5/SHELL_LOGIN(l): -DevIP=192.168.99.3; admin logged in from 192.168.99.1.
May 27 21:06:27 2026 Home_Poe %%10SHELL/6/SHELL_CMD(l): -DevIP=192.168.99.3-Task=vt0-IPAddr=192.168.99.1-User=admin; Command is display cu
May 27 21:06:33 2026 Home_Poe %%10SHELL/6/SHELL_CMD(l): -DevIP=192.168.99.3-Task=vt0-IPAddr=192.168.99.1-User=admin; Command is display int brie

```

在交换机上触发一个操作（比如登录），日志应该几秒内出现。

---

## 日常运维

**查看当前家里公网 IP：**
```bash
dig +short home.test.com A
```

**查看 IP 更新记录：**
```bash
tail -20 /var/log/switch_ip_update.log
```

**查看今天的交换机日志：**
```bash
tail -f /data/logs/home/sw/poe/h3c-poe-switch.log
```

**查看历史归档日志：**
```bash
ls -lh /data/logs/home/sw/poe/
zcat /data/logs/home/sw/poe/h3c-poe-switch.log-20260526.gz | less
```

---

## 常见问题

**Q：日志文件没有内容？**

①  检查交换机是否配置了 syslog 外发：`display info-center`

②  检查阿里云安全组是否放行了 UDP 51140,不要用默认的UDP即使你放行了也不通，不知道问我为什么，为就是浪费了20分钟排查到底是怎么回事

③  检查 switch.conf 里的 IP 是否和家里当前公网 IP 一致：
```bash
dig +short home.test.com A
cat /etc/rsyslog.d/switch.conf
```

④  手动运行一次脚本更新 IP：
```bash
bash /usr/local/bin/get_switch_ip.sh
```

**Q：switch_ip_update.log 一直报 template not found？**

模板文件丢失，重新复制：
```bash
cp rsyslog/switch.conf.template /etc/rsyslog.d/switch.conf.template
```

**Q：为什么用 local7 这个 facility？**

H3C 设备默认用 local7 发送日志，rsyslog 用 facility 区分来源，`local7.*` 只匹配交换机日志，不影响服务器自身的系统日志。
