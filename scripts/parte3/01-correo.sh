#!/usr/bin/env bash
# =============================================================
#  GIDN · Parte 3 · 01 — Correo corporativo local aislado
#  Respaldo, usuarios de demo, Postfix (MTA) y Dovecot (MDA/IMAP)
#  Retira NovaCorp (actividad anterior) de Apache sin borrar nada.
#  Uso:  sudo bash 01-correo.sh
# =============================================================
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Ejecuta con sudo"; exit 1; }
DOM=gidn-equipo1.local
CRT=/etc/pki/tls/certs/gidn.crt
KEY=/etc/pki/tls/private/gidn.key

R=/root/respaldo-pre-parte3-$(date +%Y%m%d-%H%M)
mkdir -p "$R"
cp -a /etc/postfix /etc/dovecot /etc/httpd/conf.d "$R"/
echo "== Respaldo en $R"

# ---------- Usuarios de correo / nube ----------
echo "== Usuarios"
id soporte1 &>/dev/null || useradd -m -s /sbin/nologin -G sistemas soporte1
for u in operador1 admin1 soporte1; do
  echo "-- Contraseña de correo para $u"
  passwd "$u"
done

# ---------- Postfix (MTA) ----------
echo "== Postfix"
postconf -e \
  "myhostname = mail.$DOM" \
  "mydomain = $DOM" \
  'myorigin = $mydomain' \
  'inet_interfaces = all' \
  'inet_protocols = ipv4' \
  'mydestination = $myhostname, localhost.$mydomain, localhost, $mydomain' \
  'mynetworks = 127.0.0.0/8, 192.168.1.0/24' \
  'relayhost =' \
  'home_mailbox = Maildir/' \
  'default_transport = error:Politica DLP de GIDN - correo externo prohibido' \
  'relay_transport = error:Politica DLP de GIDN - relay prohibido' \
  'smtpd_relay_restrictions = permit_mynetworks, reject_unauth_destination' \
  'smtpd_recipient_restrictions = check_recipient_access lmdb:/etc/postfix/solo_dominio_local, reject' \
  "smtpd_tls_cert_file = $CRT" \
  "smtpd_tls_key_file = $KEY" \
  'smtpd_tls_security_level = may'

cat > /etc/postfix/solo_dominio_local <<EOF
# Lista blanca DLP de GIDN.
# Solo se aceptan destinatarios del dominio interno; cualquier otro
# destinatario cae en el "reject" final de smtpd_recipient_restrictions.
# Rocky 10 ya no trae Berkeley DB (hash:), por eso el mapa es lmdb:
# Después de editar:  postmap lmdb:/etc/postfix/solo_dominio_local
$DOM   OK
EOF
postmap lmdb:/etc/postfix/solo_dominio_local
postfix check
systemctl restart postfix

# ---------- Dovecot (MDA / IMAP) ----------
echo "== Dovecot"
grep -q '^!include_try local.conf' /etc/dovecot/dovecot.conf \
  || echo '!include_try local.conf' >> /etc/dovecot/dovecot.conf
cat > /etc/dovecot/local.conf <<EOF
# GIDN: se lee al final de dovecot.conf y sobrescribe a conf.d/
# Solo IMAP (sin POP3): menos superficie de ataque
protocols = imap
# Mismo formato que home_mailbox = Maildir/ de Postfix
mail_location = maildir:~/Maildir
# Certificado del equipo (SAN incluye mail.gidn-equipo1.local)
ssl = required
ssl_cert = <$CRT
ssl_key = <$KEY
# Sin TLS no hay login; las conexiones desde localhost cuentan como seguras
disable_plaintext_auth = yes
auth_mechanisms = plain login
EOF
doveconf -n >/dev/null
systemctl restart dovecot

# ---------- Retirar NovaCorp de Apache (sin borrar archivos ni BD) ----------
echo "== Retirando NovaCorp de Apache"
for f in roundcube nextcloud; do
  [ -f /etc/httpd/conf.d/$f.conf ] && mv /etc/httpd/conf.d/$f.conf /etc/httpd/conf.d/$f.conf.novacorp-retirado
done
cat > /etc/httpd/conf.d/00-novacorp-retirada.conf <<'EOF'
# NovaCorp (actividad anterior) retirada para el proyecto GIDN.
# El código y sus bases de datos se conservan, pero ya no se sirven.
<Directory /var/www/html/cloud>
    Require all denied
</Directory>
<Directory /var/www/html/webmail>
    Require all denied
</Directory>
EOF
apachectl configtest
systemctl reload httpd

# ---------- Verificación ----------
echo; echo "== RESULTADO"
postconf mydomain mynetworks default_transport smtpd_recipient_restrictions
doveconf protocols ssl_cert mail_location
systemctl is-active postfix dovecot httpd
printf 'Subject: prueba interna GIDN\n\nHola operador1\n' | sendmail operador1@$DOM
sleep 2
ls /home/operador1/Maildir/new/ | tail -1 && echo "OK: correo interno entregado"
