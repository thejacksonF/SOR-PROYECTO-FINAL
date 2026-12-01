#!/usr/bin/env bash
# =============================================================
#  GIDN · Parte 3 · 04 — Cron de Nextcloud + exportar configs limpias
#  Copia las configuraciones de la Parte 3 (sin secretos) a
#  /home/mario/parte3/export para subirlas al repositorio.
#  Uso:  sudo bash 04-cron-y-export.sh
# =============================================================
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Ejecuta con sudo"; exit 1; }
NC=/var/www/gidn-cloud
RC=/var/www/gidn-webmail
OUT=/home/mario/parte3/export
occ() { (cd "$NC" && sudo -u apache php occ "$@"); }

# ---------- Trabajos en segundo plano de Nextcloud (cada 5 min) ----------
echo "== Cron de Nextcloud"
cat > /etc/systemd/system/nextcloud-gidn-cron.service <<EOF
[Unit]
Description=Nextcloud GIDN: trabajos en segundo plano

[Service]
Type=oneshot
User=apache
ExecStart=/usr/bin/php -f $NC/cron.php
EOF
cat > /etc/systemd/system/nextcloud-gidn-cron.timer <<'EOF'
[Unit]
Description=Ejecuta el cron de Nextcloud GIDN cada 5 minutos

[Timer]
OnBootSec=5min
OnUnitActiveSec=5min
Unit=nextcloud-gidn-cron.service

[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now nextcloud-gidn-cron.timer
occ background:cron

# ---------- Exportar configs (sin secretos) ----------
echo "== Exportando a $OUT"
rm -rf "$OUT"; mkdir -p "$OUT"/{correo,firewall,nube,web,scripts}

postconf -n                                   > "$OUT/correo/main.cf"
cp /etc/postfix/solo_dominio_local              "$OUT/correo/"
cp /etc/dovecot/local.conf                      "$OUT/correo/dovecot-local.conf"
sed -E "s#(mysql://rc_gidn:)[^@]*#\1***OCULTO***#; s#(des_key'\] = ')[^']*#\1***OCULTO***#" \
  "$RC/config/config.inc.php"                 > "$OUT/correo/roundcube-config.inc.php.ejemplo"

cp /etc/firewalld/policies/dlp-smtp-salida.xml  "$OUT/firewall/"
cp /etc/firewalld/zones/public.xml              "$OUT/firewall/"

sed -E "s/('(passwordsalt|secret|dbpassword|instanceid)' => )'[^']*'/\1'***OCULTO***'/" \
  "$NC/config/config.php"                     > "$OUT/nube/config.php.ejemplo"
cp /etc/systemd/system/nextcloud-gidn-cron.{service,timer} "$OUT/nube/"
occ config:list core --private 2>/dev/null | grep -E '"shareapi_' > "$OUT/nube/politica-compartir.txt" || true

cp /etc/httpd/conf.d/gidn.conf                  "$OUT/web/"
cp /etc/httpd/conf.d/00-novacorp-retirada.conf  "$OUT/web/"
cp /home/mario/parte3/0*.sh                     "$OUT/scripts/"

chown -R mario:mario "$OUT"

# ---------- Revisiones ----------
echo; echo "== RESULTADO"
systemctl is-active nextcloud-gidn-cron.timer
occ config:app:get core shareapi_enforce_links_password
occ config:app:get core shareapi_enforce_expire_date
occ config:app:get core shareapi_expire_after_n_days
echo "-- ¿Quedó algún secreto? (debe salir vacío)"
. /root/gidn-parte3-secretos
grep -rlF -e "$RC_DB_PASS" -e "$NC_DB_PASS" -e "$NC_ADMIN_PASS" -e "$RC_DES_KEY" "$OUT" || echo "(ninguno)"
find "$OUT" -type f | sort
