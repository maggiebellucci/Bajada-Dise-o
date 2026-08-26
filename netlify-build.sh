#!/bin/sh
# Reemplaza los placeholders de app/index.html por las variables de
# entorno SUPABASE_URL y SUPABASE_ANON_KEY configuradas en Netlify.
# No son datos secretos (la anon key está pensada para ser pública —
# lo que protege los datos es RLS en la base), esto es sólo para no
# tener que pegarlas a mano en el archivo ni versionarlas en el repo.
set -e

if [ -z "$SUPABASE_URL" ] || [ -z "$SUPABASE_ANON_KEY" ]; then
  echo "Faltan las variables de entorno SUPABASE_URL y/o SUPABASE_ANON_KEY en Netlify."
  echo "Site settings -> Environment variables, y volvé a deployar."
  exit 1
fi

sed -i "s#__SUPABASE_URL__#$SUPABASE_URL#g" app/index.html
sed -i "s#__SUPABASE_ANON_KEY__#$SUPABASE_ANON_KEY#g" app/index.html

echo "Listo: SUPABASE_URL y SUPABASE_ANON_KEY inyectadas en app/index.html"
