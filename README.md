# Infraestructura Soberana — GIDN

Proyecto final de **Sistemas Operativos de Red (SOR)**, Universidad La Salle Chihuahua.
Infraestructura on-premise de **Grupo Industrial Del Norte (GIDN)** sobre **Rocky Linux 10.3**, dominio `gidn-equipo1.local`.

| Integrante | Parte a cargo |
|---|---|
| Cristhian Loya | Red base, SSH Ed25519, permisos 3770, enlaces e inodos, auditoría de bitácoras |
| Sebas | DHCP (Kea), DNS autoritativo directo e inverso, portal HTTPS |
| Mario | Correo local aislado (Postfix, Dovecot, Roundcube), nube privada Nextcloud |

> Este repositorio **no contiene llaves privadas ni contraseñas reales**. Los archivos con secretos se publican como `*.ejemplo`, con los valores reemplazados por `***OCULTO***`.

---

## 1. Esquema de direccionamiento IP

Red LAN de GIDN: **`192.168.1.0/24`** (VMware VMnet2, solo host, sin DHCP de VMware).

| Elemento | Dirección / valor |
|---|---|
| Servidor `servidor.gidn-equipo1.local` (tarjeta `ens224`) | `192.168.1.10/24`, IP estática |
| Puerta de enlace entregada por DHCP | `192.168.1.10` |
| DNS entregado por DHCP | `192.168.1.10` |
| Pool DHCP | `192.168.1.100` – `192.168.1.150` |
| Exclusión dentro del pool | `192.168.1.120` – `192.168.1.130` |
| Reserva por MAC | `cliente1` → `192.168.1.50` |
| Tarjeta `ens160` | NAT de VMware, DHCP. Solo para salida a Internet y administración remota |
| Zona inversa | `1.168.192.in-addr.arpa` |

```
                 Internet
                    │
          [ NAT de VMware · ens160 ]
                    │
   ┌────────────────┴────────────────┐
   │  servidor.gidn-equipo1.local    │
   │  Rocky Linux 10.3               │
   │  ens224 · 192.168.1.10/24       │
   └────────────────┬────────────────┘
                    │  LAN GIDN 192.168.1.0/24 (VMnet2)
        ┌───────────┴───────────┐
   cliente1 (reserva)     clientes DHCP
   192.168.1.50           .100–.119 · .131–.150
```

## 2. Registros DNS (`gidn-equipo1.local`)

| Nombre | Tipo | Valor |
|---|---|---|
| `@` | SOA / NS | `ns1.gidn-equipo1.local.` |
| `@` | MX 10 | `mail.gidn-equipo1.local.` |
| `ns1`, `servidor`, `www`, `mail`, `cloud` | A | `192.168.1.10` |
| `cliente1` | A | `192.168.1.50` |
| `portal` | CNAME | `www` |
| `webmail` | CNAME | `mail` |
| `nube` | CNAME | `cloud` |
| `10` (zona inversa) | PTR | `servidor.gidn-equipo1.local.` |
| `50` (zona inversa) | PTR | `cliente1.gidn-equipo1.local.` |

Forwarders para nombres externos: `8.8.8.8` y `1.1.1.1`.

## 3. Servicios y puertos activos

| Servicio | Software | Puerto | Estado |
|---|---|---|---|
| Acceso remoto | OpenSSH (solo llave Ed25519) | 22/tcp | ✅ |
| DNS autoritativo | BIND 9.18 (`named`) | 53/tcp, 53/udp | ✅ Respuestas autoritativas (`aa`), probado desde el cliente |
| DHCP | Kea (`kea-dhcp4`) | 67/udp | ✅ Reserva por MAC (`cliente1` → `.50`) y DORA verificados |
| Portal web | Apache httpd + mod_ssl | 80/tcp (redirige) · 443/tcp | ✅ 301 → HTTPS y 200, abierto desde el cliente |
| Correo (MTA) | Postfix 3.8, solo entrega local | 25/tcp (solo LAN) | ✅ Interno entregado; externo rechazado (`554` / `bounced`) |
| Buzones (MDA / IMAP) | Dovecot 2.3, solo IMAP (sin POP3) | 143/tcp, 993/tcp (solo LAN) | ✅ IMAPS valida el certificado del equipo |
| Webmail | Roundcube 1.7 sobre MariaDB (`roundcube_gidn`) | 443/tcp (`webmail.` / `mail.`) | ✅ 301 → HTTPS y 200 desde el servidor. Pendiente prueba desde el cliente |
| Nube privada | Nextcloud 35 sobre MariaDB (`nextcloud_gidn`) | 443/tcp (`cloud.` / `nube.`) | ✅ 301 → HTTPS y login desde el servidor. Pendiente prueba desde el cliente |
| Base de datos | MariaDB 10.11 | 3306/tcp (solo `127.0.0.1`) | ✅ |
| SMTP saliente | **Bloqueado** (política firewalld `dlp-smtp-salida`) | 25, 465, 587 de salida | ✅ Rechazo inmediato y registro `DLP-SMTP` en el kernel |


**Validación de la Parte 2.** Se comprobaron los registros A y PTR con respuesta autoritativa (`aa`), además de SOA, NS, MX, CNAME y
la resolución de un dominio externo. El portal respondió con una redirección HTTP `301` y un `200` por HTTPS tras validar el certificado del equipo.
Desde el cliente (Windows en `VMnet2`, DHCP de VMware desactivado) se capturó el proceso DORA con `tcpdump`: el cliente recibió por reserva la `192.168.1.50`, con puerta de enlace y DNS `192.168.1.10` y concesión de 1 hora. El portal abrió en el navegador por `https://www.gidn-equipo1.local`. El firewall permite el servicio `dhcp`.

**Validación de la Parte 3.** Un correo a `operador1@gidn-equipo1.local` se entregó en su `Maildir`. Un correo a `@gmail.com` se rechazó en SMTP
(`554 5.7.1 Recipient address rejected: Access denied`) y, enviado desde la cola local, rebotó con `status=bounced (Politica DLP de GIDN - correo externo prohibido)`.
Las conexiones del servidor hacia los puertos 25, 465 y 587 de Internet se rechazaron al instante y quedaron registradas con el prefijo `DLP-SMTP`, mientras que el 443 siguió abierto.
Webmail y nube responden por nombre con el certificado del equipo. La instancia anterior de NovaCorp quedó retirada de Apache.

## 4. Estructura del repositorio

```
configs/
  red/       lan-gidn.nmconnection        IP estática de la LAN
  ssh/       00-gidn.conf                 sshd: solo llaves, sin contraseña ni root
  dhcp/      kea-dhcp4.conf               pool, exclusión y reserva por MAC
  dns/       named.conf y zonas           directa e inversa
  web/       gidn.conf                    VirtualHosts HTTPS y redirección
  web/       00-novacorp-retirada.conf    bloquea la instancia anterior (NovaCorp)
  correo/    main.cf, solo_dominio_local  aislamiento del correo (DLP)
             dovecot-local.conf           IMAP con TLS del equipo
             roundcube-config.inc.php.ejemplo
  firewall/  dlp-smtp-salida.xml          bloqueo de SMTP saliente
             public.xml                   zona: correo, DNS y web solo desde la LAN
  nube/      config.php.ejemplo           Nextcloud sin secretos
             nextcloud-gidn-cron.*        trabajos en segundo plano (timer systemd)
             politica-compartir.txt       enlaces con contraseña y vencimiento
scripts/
  auditoria-logs.sh                       auditoría de bitácoras (grep | sort | uniq -c)
  parte3/                                 despliegue de correo, firewall, webmail y nube
docs/                                     reporte técnico y capturas
```

## 5. Seguridad del servidor (Parte 1)

**SSH** (`configs/ssh/00-gidn.conf`): `PasswordAuthentication no`, `PermitRootLogin no`, `AuthenticationMethods publickey` y solo algoritmos `ssh-ed25519`. Permisos: `~/.ssh` en `700`, `authorized_keys` y la llave privada en `600`.

**Carpeta colaborativa de Operaciones** `/srv/gidn/operaciones`, permisos **`3770`** (`drwxrws--T root:operaciones`):

- `2` SetGID: los archivos nuevos heredan el grupo `operaciones`.
- `1` Sticky bit: cada usuario solo puede borrar sus propios archivos.
- `770`: dueño y grupo con acceso total; el resto, ninguno.

Grupos de área en Linux: `operaciones`, `administracion` y `sistemas`.

## 6. Correo aislado y nube privada (Parte 3)

**Aislamiento del correo (DLP), en tres capas:**

1. **SMTP de entrada** (`smtpd_recipient_restrictions`): la lista blanca `solo_dominio_local` acepta solo destinatarios `@gidn-equipo1.local`; cualquier otro recibe `554`. `mynetworks` limita el envío a `127.0.0.0/8` y `192.168.1.0/24`.
2. **Cola local** (`default_transport` y `relay_transport = error:`): todo lo que no sea entrega local rebota con el aviso de la política DLP. No hay `relayhost`.
3. **Firewall** (`dlp-smtp-salida`, de `HOST` a `ANY`): rechaza y registra cualquier conexión saliente a 25/465/587, aunque se cambie la configuración de Postfix.

Rocky 10 no incluye Berkeley DB, por eso los mapas de Postfix usan `lmdb:` en lugar de `hash:`.

**Nube privada:** Nextcloud guarda los **metadatos** (usuarios, grupos, cuotas, recursos compartidos e índice de archivos) en MariaDB, en la BD `nextcloud_gidn` con el usuario dedicado `nc_gidn`. Los **archivos físicos** quedan fuera del directorio web, en `/srv/nube-datos`.

| Usuario | Grupo | Cuota |
|---|---|---|
| `operador1` | Operaciones | 1 GB |
| `admin1` | Administracion | 1 GB |
| `soporte1` | Sistemas | 1 GB |

Los enlaces públicos exigen **contraseña** y **fecha de vencimiento** (7 días por defecto, obligatoria). Los mismos usuarios tienen buzón `@gidn-equipo1.local`.

## 7. Comandos de verificación rápida

```bash
# Red
ip -br a                                   # ens224 con 192.168.1.10/24
ip route

# SSH
sudo sshd -T | grep -Ei "^(passwordauthentication|permitrootlogin|authenticationmethods)"
ssh -o PubkeyAuthentication=no usuario@192.168.1.10   # debe dar Permission denied (publickey)

# Permisos e inodos
stat -c "%a %A %U:%G %n" /srv/gidn/operaciones        # 3770 drwxrws--T
sudo ls -li /srv/gidn/operaciones                     # duro = mismo inodo; simbólico = otro

# Auditoría de bitácoras
sudo ./scripts/auditoria-logs.sh

# DNS (bandera aa = respuesta autoritativa)
dig @192.168.1.10 www.gidn-equipo1.local
dig @192.168.1.10 gidn-equipo1.local MX
dig @192.168.1.10 -x 192.168.1.10

# DHCP
sudo journalctl -u kea-dhcp4 | grep DHCP4_LEASE_ALLOC
sudo cat /var/lib/kea/kea-leases4.csv

# Web
curl -I  http://www.gidn-equipo1.local                # 301 a https
curl -kI https://www.gidn-equipo1.local               # 200

# Correo aislado
postconf default_transport smtpd_recipient_restrictions   # error:Politica DLP... / lista blanca
printf 'Subject: x\n\nx\n' | sendmail alguien@gmail.com
sudo journalctl -u postfix | grep -E "status=(sent|bounced)"   # bounced (Politica DLP...)
sudo firewall-cmd --info-policy dlp-smtp-salida
timeout 5 bash -c '</dev/tcp/smtp.gmail.com/587' || echo BLOQUEADO
sudo journalctl -k | grep DLP-SMTP

# Nube
cd /var/www/gidn-cloud
sudo -u apache php occ status
sudo -u apache php occ group:list
sudo -u apache php occ user:info operador1                # grupo y cuota
sudo -u apache php occ config:app:get core shareapi_enforce_links_password   # yes

# Estado de todos los servicios
systemctl is-active sshd named kea-dhcp4 httpd postfix dovecot mariadb nextcloud-gidn-cron.timer
sudo firewall-cmd --list-all
```
