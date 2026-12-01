#!/usr/bin/env bash
# =============================================================
#  GIDN · Parte 3 · 03 — Roundcube + Nextcloud sobre MariaDB
#  - BD y usuario dedicados para cada aplicación
#  - Roundcube en https://webmail.gidn-equipo1.local
#  - Nextcloud en https://cloud.gidn-equipo1.local, datos físicos en /srv/nube-datos
#  - Grupos por área, cuotas, enlaces con contraseña y vencimiento obligatorios
#  Las contraseñas generadas quedan SOLO en /root/gidn-parte3-secretos (600).
#  Uso:  sudo bash 03-webmail-nube.sh
# =============================================================
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Ejecuta con sudo"; exit 1; }
DOM=gidn-equipo1.local
RC=/var/www/gidn-webmail
NC=/var/www/gidn-cloud
DATOS=/srv/nube-datos
SEC=/root/gidn-parte3-secretos

# ---------- Secretos (hex: sin / ni + que rompan el DSN) ----------
if [ ! -f "$SEC" ]; then
  umask 077
  cat > "$SEC" <<EOF
RC_DB_PASS=$(openssl rand -hex 16)
NC_DB_PASS=$(openssl rand -hex 16)
NC_ADMIN_PASS=$(openssl rand -hex 12)
RC_DES_KEY=$(openssl rand -hex 12)
EOF
fi
# shellcheck disable=SC1090
. "$SEC"

# ---------- MariaDB ----------
echo "== MariaDB"
mariadb <<SQL
CREATE DATABASE IF NOT EXISTS roundcube_gidn CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS 'rc_gidn'@'localhost' IDENTIFIED BY '$RC_DB_PASS';
GRANT ALL PRIVILEGES ON roundcube_gidn.* TO 'rc_gidn'@'localhost';
CREATE DATABASE IF NOT EXISTS nextcloud_gidn CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
CREATE USER IF NOT EXISTS 'nc_gidn'@'localhost' IDENTIFIED BY '$NC_DB_PASS';
GRANT ALL PRIVILEGES ON nextcloud_gidn.* TO 'nc_gidn'@'localhost';
FLUSH PRIVILEGES;
SQL

# ---------- Roundcube (copia limpia del código 1.7.6 ya instalado) ----------
echo "== Roundcube"
if [ ! -d "$RC" ]; then
  cp -a /var/www/html/webmail "$RC"
  rm -f "$RC"/config/config.inc.php
  rm -rf "$RC"/logs/* "$RC"/temp/*
fi
[ -d "$RC/public_html" ] || { echo "No existe $RC/public_html"; exit 1; }
if ! mariadb roundcube_gidn -Nse "SHOW TABLES LIKE 'users'" | grep -q users; then
  mariadb roundcube_gidn < "$RC/SQL/mysql.initial.sql"
fi
cat > "$RC/config/config.inc.php" <<EOF
<?php
// Roundcube de GIDN
\$config['db_dsnw'] = 'mysql://rc_gidn:$RC_DB_PASS@localhost/roundcube_gidn';
\$config['imap_host'] = 'localhost:143';   // Dovecot (loopback = conexión segura)
\$config['smtp_host'] = 'localhost:25';    // Postfix; él aplica la política DLP
\$config['smtp_user'] = '';                // sin AUTH: Postfix confía en 127.0.0.1
\$config['smtp_pass'] = '';
\$config['mail_domain'] = '$DOM';
\$config['username_domain'] = '$DOM';
\$config['product_name'] = 'Webmail GIDN';
\$config['des_key'] = '$RC_DES_KEY';
\$config['skin'] = 'elastic';
\$config['plugins'] = ['archive', 'zipdownload'];
\$config['language'] = 'es_ES';
\$config['enable_installer'] = false;
EOF
chown root:apache "$RC/config/config.inc.php"; chmod 640 "$RC/config/config.inc.php"
chown -R apache:apache "$RC/temp" "$RC/logs"
rm -rf "$RC/installer"
semanage fcontext -a -t httpd_sys_rw_content_t "$RC/(temp|logs)(/.*)?" 2>/dev/null || true
restorecon -R "$RC"

# ---------- Nextcloud ----------
echo "== Nextcloud"
if [ ! -f "$NC/occ" ]; then
  T=$(mktemp -d)
  curl -fL -o "$T/nc.tar.bz2" https://download.nextcloud.com/server/releases/latest.tar.bz2
  tar xjf "$T/nc.tar.bz2" -C "$T"
  mv "$T/nextcloud" "$NC"; rm -rf "$T"
fi
mkdir -p "$DATOS"
chown -R apache:apache "$NC" "$DATOS"; chmod 750 "$DATOS"
semanage fcontext -a -t httpd_sys_rw_content_t "$NC/(config|apps|data)(/.*)?" 2>/dev/null || true
semanage fcontext -a -t httpd_sys_rw_content_t "$NC/\.(htaccess|user\.ini)" 2>/dev/null || true
semanage fcontext -a -t httpd_sys_rw_content_t "$DATOS(/.*)?" 2>/dev/null || true
restorecon -R "$NC" "$DATOS"

occ() { (cd "$NC" && sudo -u apache php -d memory_limit=512M occ "$@"); }
if ! occ status 2>/dev/null | grep -q 'installed: true'; then
  occ maintenance:install --database mysql \
    --database-name nextcloud_gidn --database-user nc_gidn --database-pass "$NC_DB_PASS" \
    --database-host localhost --admin-user admin --admin-pass "$NC_ADMIN_PASS" \
    --data-dir "$DATOS"
fi
occ config:system:set trusted_domains 0 --value=cloud.$DOM
occ config:system:set trusted_domains 1 --value=nube.$DOM
occ config:system:set overwrite.cli.url --value=https://cloud.$DOM
occ config:system:set default_phone_region --value=MX
occ config:system:set default_language --value=es

# Grupos por área de GIDN
for g in Operaciones Administracion Sistemas; do occ group:add "$g" >/dev/null 2>&1 || true; done
# Usuarios de demo (mismos nombres que en el correo) + cuotas
for ug in operador1:Operaciones admin1:Administracion soporte1:Sistemas; do
  u=${ug%%:*}; g=${ug#*:}
  if ! occ user:info "$u" >/dev/null 2>&1; then
    read -rsp "-- Contraseña de Nextcloud para $u: " P; echo
    (cd "$NC" && sudo -u apache env OC_PASS="$P" php occ user:add --password-from-env --group="$g" "$u")
  fi
  occ user:setting "$u" files quota "1 GB"
done

# DLP: enlaces públicos con contraseña y vencimiento OBLIGATORIOS (7 días)
occ config:app:set core shareapi_enforce_links_password --value=yes
occ config:app:set core shareapi_default_expire_date --value=yes
occ config:app:set core shareapi_enforce_expire_date --value=yes
occ config:app:set core shareapi_expire_after_n_days --value=7

# ---------- Apache: VirtualHosts de webmail y nube ----------
echo "== Apache"
if ! grep -q gidn-webmail /etc/httpd/conf.d/gidn.conf; then
cat >> /etc/httpd/conf.d/gidn.conf <<'EOF'

# ---------- Webmail (Roundcube) — Parte 3 ----------
<VirtualHost *:80>
    ServerName webmail.gidn-equipo1.local
    ServerAlias mail.gidn-equipo1.local
    Redirect permanent / https://webmail.gidn-equipo1.local/
</VirtualHost>

<VirtualHost *:443>
    ServerName webmail.gidn-equipo1.local
    ServerAlias mail.gidn-equipo1.local
    # Roundcube 1.7: solo public_html es visible; config, logs y SQL quedan fuera
    DocumentRoot /var/www/gidn-webmail/public_html

    SSLEngine on
    SSLCertificateFile /etc/pki/tls/certs/gidn.crt
    SSLCertificateKeyFile /etc/pki/tls/private/gidn.key

    <Directory /var/www/gidn-webmail/public_html>
        Options -Indexes
        AllowOverride All
        Require all granted
        DirectoryIndex index.php
    </Directory>

    ErrorLog logs/gidn-webmail_error.log
    CustomLog logs/gidn-webmail_access.log combined
</VirtualHost>

# ---------- Nube privada (Nextcloud) — Parte 3 ----------
<VirtualHost *:80>
    ServerName cloud.gidn-equipo1.local
    ServerAlias nube.gidn-equipo1.local
    Redirect permanent / https://cloud.gidn-equipo1.local/
</VirtualHost>

<VirtualHost *:443>
    ServerName cloud.gidn-equipo1.local
    ServerAlias nube.gidn-equipo1.local
    DocumentRoot /var/www/gidn-cloud

    SSLEngine on
    SSLCertificateFile /etc/pki/tls/certs/gidn.crt
    SSLCertificateKeyFile /etc/pki/tls/private/gidn.key
    Header always set Strict-Transport-Security "max-age=15552000"

    <Directory /var/www/gidn-cloud>
        Options FollowSymLinks MultiViews
        AllowOverride All
        Require all granted
    </Directory>

    ErrorLog logs/gidn-cloud_error.log
    CustomLog logs/gidn-cloud_access.log combined
</VirtualHost>
EOF
fi
apachectl configtest
systemctl reload httpd

# ---------- Verificación ----------
echo; echo "== RESULTADO"
C=/etc/pki/tls/certs/gidn.crt; IP=192.168.1.10
for h in webmail mail cloud nube www; do
  printf "%-8s http  -> %s\n" $h "$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' --resolve $h.$DOM:80:$IP http://$h.$DOM/)"
done
for h in webmail cloud www; do
  printf "%-8s https -> %s\n" $h "$(curl -s -o /dev/null -w '%{http_code}' --cacert $C --resolve $h.$DOM:443:$IP https://$h.$DOM/)"
done
mariadb -e "SELECT User,Host FROM mysql.user WHERE User LIKE '%gidn'; SHOW DATABASES LIKE '%gidn';"
occ status
occ group:list
for u in operador1 admin1 soporte1; do occ user:info "$u" | grep -E "user_id|quota|groups" -A1 | grep -v "^--" || true; done
echo "Contraseñas generadas (no subir al repo): $SEC"
