# Bajadas de Diseño — puesta en marcha

Guía paso a paso para dejar esto funcionando. Es todo copiar y pegar,
no hace falta programar. Calculá una hora la primera vez.

## Qué hay en esta carpeta

- `schema.sql` — todo lo que hay que correr en Supabase (tablas, permisos, bucket).
- `app/index.html` — la app entera (un solo archivo, con el SDK de Supabase por CDN).
- `app/manifest.json`, `app/service-worker.js`, `app/icons/` — para que se pueda instalar como app en el celular.
- `supabase/functions/notify/index.ts` — la función que manda los mails.
- `netlify.toml`, `netlify-build.sh` — configuración de deploy.

---

## 1. Crear el proyecto en Supabase

1. Andá a [supabase.com](https://supabase.com) → **New project**.
2. Elegí nombre, contraseña de base de datos (guardala) y región (la más cercana a Argentina suele ser `sa-east-1` / São Paulo si está disponible).
3. Esperá 1-2 minutos a que el proyecto termine de crearse.

## 2. Correr el SQL

1. En el panel de Supabase, andá a **SQL Editor** → **New query**.
2. Abrí `schema.sql`, copialo entero y pegalo ahí.
3. Tocá **Run**. Tiene que terminar sin errores (algunos avisos en gris tipo "does not exist, skipping" son normales la primera vez).
4. Esto ya te crea las tablas, los permisos, el bucket de archivos y dos marcas + seis tipos de pieza de ejemplo. Los vas a poder editar desde la app una vez que entres como admin (paso 8).

## 3. Activar el login por magic link

1. **Authentication → Providers → Email**: dejalo activado (viene así por defecto). No hace falta ninguna otra configuración para que funcione el link mágico.
2. **Authentication → URL Configuration**:
   - **Site URL**: la URL final de tu app en Netlify (si todavía no la tenés, poné algo provisorio como `http://localhost:3000` y volvé a este paso después del paso 10).
   - **Redirect URLs**: agregá esa misma URL.
3. Si vas a probar en varios dispositivos o everyone entra desde el mismo mail de prueba muchas veces seguidas, Supabase tiene un límite de mails por hora en el plan gratuito — para probar rápido sin límite podés generar el link manualmen desde **Authentication → Users** en vez de esperar el mail.

## 4. Cuenta de Resend (para los mails de aviso)

1. Creá una cuenta gratis en [resend.com](https://resend.com).
2. **API Keys** → creá una y copiala.
3. Sin verificar un dominio propio, Resend te deja mandar mails de prueba sólo a la cuenta con la que te registraste (dominio `onboarding@resend.dev` como remitente). Para mandarle mails de verdad a todo el equipo, verificá tu dominio en Resend → Domains (agregar unos registros DNS) y usá `avisos@tudominio.com` como remitente.

## 5. Desplegar la Edge Function

Necesitás el [CLI de Supabase](https://supabase.com/docs/guides/cli) instalado (`npm install -g supabase`).

```
supabase login
supabase link --project-ref TU-PROJECT-REF   # está en la URL del proyecto
supabase functions deploy notify --no-verify-jwt
```

`--no-verify-jwt` es necesario porque a esta función la llama el Database Webhook de Supabase, no un usuario logueado.

Después configurale las variables (**Edge Functions → notify → Settings**, o por CLI):

```
supabase secrets set RESEND_API_KEY=re_xxxxxxxx
supabase secrets set RESEND_FROM="Bajadas de Diseño <onboarding@resend.dev>"
supabase secrets set WEBHOOK_SECRET=elegí-una-frase-larga-y-random
supabase secrets set APP_URL=https://tu-app.netlify.app
```

(`SUPABASE_URL` y `SUPABASE_SERVICE_ROLE_KEY` ya están disponibles automáticamente dentro de toda Edge Function, no hace falta configurarlas.)

## 6. Conectar el aviso automático (Database Webhook)

1. **Database → Webhooks → Create a new hook**.
2. Nombre: `notify-pedidos`. Tabla: `pedidos`. Eventos: `Insert` y `Update`.
3. Tipo: **Supabase Edge Functions** → elegí la función `notify`.
4. En **HTTP Headers**, agregá `x-webhook-secret` con el mismo valor que pusiste en `WEBHOOK_SECRET` arriba.
5. Guardar.

## 7. Hacerte admin la primera vez

Esto es el único paso "a mano": alguien tiene que ser el primer admin para poder asignarle rol al resto.

1. Entrá una vez a la app (paso 10) con tu mail y pedí el magic link, para que se cree tu usuario.
2. En Supabase, **SQL Editor**, corré (con tu mail):

```sql
update profiles set rol = 'admin' where email = 'tu-mail@agencia.com';
```

3. Desde ahí, entrás a la app como admin → pestaña **Usuarios** → le asignás rol a todo el resto del equipo (account manager / diseñadora). Nadie puede operar hasta que un admin le asigna el rol — es a propósito, así nadie con el link entra a mirar pedidos ajenos.

## 8. Las claves de Supabase para el frontend

En **Project Settings → API** vas a encontrar:
- **Project URL** (`https://xxxx.supabase.co`)
- **anon public key**

Estas dos NO son secretas — están pensadas para estar en el código del navegador. Lo que protege los datos es Row Level Security (ya configurado en el SQL), no ocultar esta clave.

## 9. Deploy en Netlify

**Opción recomendada — con variables de entorno:**

1. Subí esta carpeta a un repo de GitHub (o arrastrá la carpeta entera a [app.netlify.com/drop](https://app.netlify.com/drop) para una prueba rápida sin repo).
2. En Netlify: **Add new site → Import from Git**, elegí el repo.
3. **Site settings → Environment variables**, agregá:
   - `SUPABASE_URL` = tu Project URL
   - `SUPABASE_ANON_KEY` = tu anon public key
4. Deploy. `netlify.toml` ya está configurado para publicar la carpeta `app/` y reemplazar esas dos variables en `index.html` durante el build.

**Opción rápida — sin Netlify, para probar en tu compu:** abrí `app/index.html` con un editor de texto, reemplazá manualmente `__SUPABASE_URL__` y `__SUPABASE_ANON_KEY__` por los valores reales, y abrí el archivo con un servidor local (por ejemplo `npx serve app`). Como es `file://` sin servidor a veces el navegador bloquea el service worker — usá un servidor local aunque sea simple.

5. Una vez que tengas la URL final de Netlify, volvé al paso 3 y actualizá **Site URL** / **Redirect URLs** en Supabase con esa URL real.

## 10. Instalar como app en el celular

- **Android (Chrome)**: entrar a la URL → menú (⋮) → "Instalar app" o "Agregar a pantalla de inicio".
- **iPhone (Safari)**: entrar a la URL → botón compartir → "Agregar a pantalla de inicio".

Va a quedar con ícono propio y abrir sin la barra del navegador.

## 11. Checklist de verificación

- [ ] Entrar con un mail de account manager, cargar un pedido con una imagen adjunta.
- [ ] Que llegue el mail de "nuevo pedido" (si ya lo asignaste al crear) o tomarlo desde una cuenta de diseñadora y confirmar que ahí sí llega el mail.
- [ ] Como diseñadora: tomar el pedido, marcar en proceso, subir una propuesta, pasar a revisión.
- [ ] Como AM: confirmar que llegó el mail de "en revisión", aprobar o pedir cambios.
- [ ] Si pediste cambios: confirmar que la ronda avanzó y que a la diseñadora le llegó el aviso.
- [ ] Marcar como entregado y confirmar que quedó la fecha de entrega.
- [ ] Probar con dos pestañas abiertas (una AM, una diseñadora) que los cambios aparecen sin recargar.
- [ ] Intentar subir un .mp4 y confirmar que la app pide el link de Drive en cambio.
- [ ] Como admin: ver el tablero completo, filtrar por marca, reasignar un pedido.

---

## Supuestos y cosas para revisar

Cosas donde tomé una decisión de diseño en lugar de dejarlas ambiguas — valía la pena que las conozcas antes de que el equipo dependa de esto todos los días:

- **Un account manager sólo ve sus propios pedidos**, no los de otros AMs aunque sean de la misma marca. Si en realidad varios AMs comparten cuentas y necesitan verse entre sí, es un cambio de una policy en `schema.sql` (`pedidos_select`), avisame y lo ajusto.
- **"Entregado" es una acción manual** del AM o el admin (no pasa solo al aprobar). Si preferís que se marque entregado automáticamente al aprobar, se saca un paso del flujo.
- **El aviso de "pedido nuevo" se dispara cuando se ASIGNA una diseñadora**, no en el instante en que entra a la cola sin asignar (ahí no hay a quién avisarle todavía). Si además querés avisar a todas las diseñadoras activas cuando algo entra sin asignar, es un caso más para agregar en la Edge Function.
- **Campaña es texto libre**, no un desplegable — a diferencia de marca y tipo de pieza. Las campañas cambian todo el tiempo (mensuales) así que forzarlas a un catálogo fijo iba a generar más fricción que la que evita.
- **Las métricas del admin son básicas** (total, activos, vencidos, rondas promedio, tiempo promedio de entrega), calculadas al vuelo en el navegador. No es un dashboard analítico — si con el tiempo necesitás algo más armado (por marca, por diseñadora, por mes), lo charlamos aparte.
- **Realtime depende de que Supabase aplique RLS a `postgres_changes`** (así funciona en las versiones actuales). Si notás que a alguien le llegan actualizaciones de pedidos que no le corresponden, es una señal de que el proyecto tiene una versión vieja del motor de Realtime — avisame.
- **No pude probar esto contra un proyecto de Supabase real** desde donde armé el código (no tengo forma de crear uno ni de mandar mails de verdad desde acá). Sí probé a fondo dos cosas por separado: las 23 reglas de permisos (RLS + la máquina de estados) contra un Postgres real haciendo de doble de Supabase, y toda la interacción de la interfaz (crear pedido, tomar, subir archivo, aprobar, pedir cambios, admin) contra un simulador del cliente de Supabase. Lo que **no** quedó probado end-to-end es la conexión real con tu proyecto: magic link llegando de verdad, subida de archivos al bucket real, y el webhook disparando el mail. Hacé el checklist del paso 11 con calma la primera vez.
- El manifest + service worker son dos archivos aparte (`manifest.json`, `service-worker.js`) aunque pediste "un solo archivo": es una limitación real de cómo funcionan las PWA, no una elección — un service worker tiene que sevirse como su propio archivo para que el navegador lo pueda instalar. El HTML sí quedó en un solo archivo, con todo el CSS y JS adentro.
