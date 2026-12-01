#!/usr/bin/env bash
# =============================================================
#  GIDN · Parte 3 · 02 — Firewall del correo
#  - Política dlp-smtp-salida: el servidor NO puede abrir conexiones
#    SMTP (25/465/587) hacia Internet (defensa en profundidad).
#  - Entrada de SMTP/IMAP/IMAPS solo desde la LAN 192.168.1.0/24.
#  Uso:  sudo bash 02-firewall.sh
# =============================================================
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Ejecuta con sudo"; exit 1; }
LAN=192.168.1.0/24
ZONA=$(firewall-cmd --get-zone-of-interface=ens224)

prueba25() { timeout 6 bash -c '</dev/tcp/gmail-smtp-in.l.google.com/25' 2>/dev/null && echo "ABIERTO" || echo "BLOQUEADO"; }

echo "== Estado actual (zona $ZONA)"
firewall-cmd --list-all --zone="$ZONA"
echo "== ANTES: puerto 25 saliente -> $(prueba25)"

# ---------- Salida: bloqueo SMTP ----------
if ! firewall-cmd --permanent --get-policies | grep -qw dlp-smtp-salida; then
  firewall-cmd --permanent --new-policy dlp-smtp-salida
fi
firewall-cmd --permanent --policy dlp-smtp-salida --set-description "GIDN DLP: bloquea SMTP saliente desde el servidor"
firewall-cmd --permanent --policy dlp-smtp-salida --add-ingress-zone HOST
firewall-cmd --permanent --policy dlp-smtp-salida --add-egress-zone ANY
for p in 25 465 587; do
  firewall-cmd --permanent --policy dlp-smtp-salida \
    --add-rich-rule="rule family=\"ipv4\" port port=\"$p\" protocol=\"tcp\" log prefix=\"DLP-SMTP \" level=\"warning\" reject"
done

# ---------- Entrada: correo solo desde la LAN ----------
for s in smtp imap imaps; do
  firewall-cmd --permanent --zone="$ZONA" \
    --add-rich-rule="rule family=\"ipv4\" source address=\"$LAN\" service name=\"$s\" accept"
done

firewall-cmd --reload

echo; echo "== RESULTADO"
firewall-cmd --info-policy dlp-smtp-salida
firewall-cmd --list-rich-rules --zone="$ZONA"
echo "== DESPUÉS: puerto 25 saliente -> $(prueba25)"
