#!/bin/bash
# Lance les tests de la base locale (tests/tests.sql).
# La base doit être démarrée (scripts/lancer_bdd.command).

cd "$(dirname "$0")/.." || exit 1

docker compose exec -T postgres psql -U jeu -d jeu -f /tests/tests.sql
code=$?

echo
if [ $code -eq 0 ]; then
    echo "Tous les tests sont passés."
else
    echo "Au moins un test a échoué (ou la base n'est pas démarrée)."
fi
read -r -p "Appuyer sur Entrée pour fermer..."
exit $code
