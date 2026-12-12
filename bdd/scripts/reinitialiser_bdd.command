#!/bin/bash
# Supprime la base locale et la recrée à partir de schema.sql et donnees_test.sql.
# À faire après une modification de schema.sql.

DOSSIER_SCRIPTS="$(cd "$(dirname "$0")" && pwd)"
cd "$DOSSIER_SCRIPTS/.." || exit 1

echo "Toutes les données de la base LOCALE vont être effacées (la VM n'est pas concernée)."
read -r -p "Continuer ? (o/n) " reponse
if [ "$reponse" != "o" ]; then
    echo "Annulé."
    exit 0
fi

docker compose down -v
exec "$DOSSIER_SCRIPTS/lancer_bdd.command"
