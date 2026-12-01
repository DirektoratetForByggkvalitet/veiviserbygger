# The factory in this project

What this project adds to the factory's agents. Each agent reads **Project**
and the sections for its own step, from the main checkout, and follows them as
part of its instructions. The agents themselves (`.claude/agents/`) are the
same in every project and are replaced when the factory is updated, so
everything that is true only here belongs in this file.

Keep it short and concrete: rules an agent can act on, with the paths and
docs they rest on. A section with nothing to add says `Nothing for this
project.` and nothing else.

## Project

Veiviserbygger is a builder for [losen](https://github.com/DirektoratetForByggkvalitet/losen)
wizards, made by Direktoratet for byggkvalitet. Editors sign in and build
wizards in the editor (`apps/web`); citizens and other end users run the
published wizards, embedded on third-party sites through `embed.js`. It is
single-tenant: each organisation deploys its own instance and Firebase project.
`AGENTS.md` is the binding description of the architecture, the commands and
the conventions; `README.md` covers deployment, env vars, the Firebase security
rules and the embed/CSP requirements. No doc marks points as decided or open,
and none names who decides what: anything this file sends to a person goes to
the repo's maintainers through the pull request.

## Running the app

Don't start the app. `npm run dev` starts the Vite server (port 3000), the API
(4444) and the Firebase emulators on fixed ports (9099, 8080, 9199, 4004), and
the emulators read and write one shared data directory (`apps/emulators/data`),
so parallel jobs would collide on both. It also needs a Java JDK. Verify
behaviour with jest tests instead (colocated under `__tests__`/`__test__`, node
environment, no DOM rendering), and for UI changes read the changed components
and their `Styles.module.scss`. Reviewers read the changed TSX/SCSS rather than
opening pages.

## Upstream

Nothing for this project.

## Intake

- REJECT a change that makes the API write to Firestore or Storage: per
  `AGENTS.md`, the API only reads, and all edits go from the browser through
  the client SDK under the security rules.
- REJECT a change that makes the embed bundle (`apps/web/src/embed/`) depend on
  Firebase client auth or the editor UI (`AGENTS.md`, «Two builds from one
  app»).
- NEEDS-INFO when the work needs a change in the `losen` package itself (its
  runtime, its schema format or its rendering): that repo has no factory, and a
  person must make or arrange that change first.
- NEEDS-INFO when the work adds multi-tenancy, roles or per-user permissions:
  the README describes the service as single-tenant where every signed-in user
  may edit everything.

## Approver

Also ESCALATE when the change:

- changes the Firestore data model: a type, field or node type in
  `packages/types/index.ts`, or a path or converter in
  `packages/shared/firestore.ts` (wizards already stored must still load and
  compile);
- changes anything under `apps/web/src/embed/`, or what the embed build
  produces (`BUILD_TARGET=embed` in `apps/web/vite.config.ts`): it runs on
  third-party sites under their CSP (README, «Embeds and Content Security
  Policy»);
- changes sign-in or access: `apps/web/src/context/FirebaseProvider.tsx`, the
  auth or OIDC code in `apps/web/src/services/firebase/`,
  `apps/emulators/firestore.rules` or `storage.rules`, the security rules in
  `README.md`, or which API routes exist and what they return without
  authentication (`apps/api/src/routes/`, `apps/api/src/server.ts`, CORS);
- changes `Dockerfile`, `docker/`, `docker-compose.yml`, `heroku.yml`,
  `.github/workflows/`, `turbo.json`, any `package.json` dependency or
  `package-lock.json`, or the `.env.development` files.

## Security

- **Sign-in**: Firebase Auth, with optional OIDC SSO (`loginWithOidc` in
  `apps/web/src/context/FirebaseProvider.tsx`, configured by
  `PUBLIC_FIREBASE_AUTH_OIDC_*`). The only access rule is "signed in": the
  Firestore rules (`apps/emulators/firestore.rules`, mirrored in `README.md`)
  let any authenticated user read and write everything under `/wizards/`.
  Storage allows writes when signed in and reads for anyone.
- **The API has no authentication.** Every route in `apps/api/src/routes/` is
  public and uses the admin SDK, which bypasses the security rules. So check
  that a change does not widen what is public:
  - `GET /wizard/:wizardId/:versionId?` returns the compiled schema for any
    version, drafts included, to anyone who knows the ids;
  - `GET /storage/:path` proxies any file in the bucket by path via a signed
    URL: watch for path handling that reaches files outside the uploads;
  - `GET /config` exposes every env var prefixed `PUBLIC_` or `FEATURE_FLAG_`:
    a secret must never get one of those prefixes.
- **CORS** is `origin: '*'` in `apps/api/src/server.ts`, because embeds run on
  other domains. Nothing that needs a credential may be added to the API under
  that policy.
- **User-supplied HTML**: rich text from the TipTap editor is stored as HTML,
  cleaned in `processHtml` (`apps/api/src/utils/losen.ts`) and rendered by
  losen in the embed on third-party sites, and with `dangerouslySetInnerHTML`
  in `apps/web/src/components/Editor`, `TableEditor` and `Intro/IntroPage.tsx`.
  Treat any change to how that HTML is cleaned or rendered as an XSS question.
- **Secrets**: `GOOGLE_APPLICATION_CREDENTIALS` (base64 service account) and
  `REDIS_URL` come from the environment only. The values in
  `apps/*/.env.development` are emulator placeholders; nothing real goes in a
  checked-in file. Local overrides go in the gitignored `.env.local`.

## UI

- The editor (`apps/web`) is React with per-component SCSS modules
  (`src/components/<Name>/Styles.module.scss`) and global settings and tokens
  in `apps/web/src/styles/1_settings/` (`_colors.scss`, `_vars.scss`,
  `_type.scss`, `_mixins.scss`). Use those variables and mixins, not new hard-coded
  colours or sizes, and reuse the components in `src/components/` (`Button`,
  `Dropdown`, `Modal`, `Input`, ...) before adding new ones. Icons come from
  `lucide-react`. No design-system doc exists beyond the code.
- Sass uses the module system (`@use`, `math.div`), not the deprecated slash
  division or `@import`.
- The published wizard is rendered by the `losen` package, not by this repo's
  styles: a change to how an end user's wizard looks belongs in losen.

## UX

- Two kinds of users: editors, signed in, building and publishing wizards in
  the editor; and end users (citizens, often on a phone), who run a published
  wizard embedded on another organisation's site and never see the editor.
- The editor copy is Norwegian bokmål. Use the words the UI already uses:
  veiviser (wizard), side, resultat, utkast (draft), versjon, publisere, mal
  (template), felt, valg, vilkår/logikk (conditions), node. Keep error messages
  and empty states in the same tone as existing ones in
  `apps/web/src/components/` and `apps/web/src/modals/`.

## Data

- The model is Firestore, stored as a flat, normalized node graph: `wizards/{id}`
  → `versions/{versionId}` → `nodes/{nodeId}`, with pages and content pointing
  at nodes by `DocumentReference` in `OrderedMap`s. `AGENTS.md`, «Firestore
  data model», describes it; the types are in `packages/types/index.ts` and
  every path and converter in `packages/shared/firestore.ts`, shared by the
  client (`apps/web/src/services/firebase/utils/db.ts`) and admin
  (`apps/api/src/services/firestore/utils.ts`) SDKs.
- Keep it flat: a node holds references to other nodes, never copies of them.
  A new Firestore path or converter goes in `packages/shared/firestore.ts`,
  never in one of the apps.
- A new page-content type needs both its type in `PageContent` and a matching
  `transform*` in `apps/api/src/utils/losen.ts`.
- There are no migrations: documents already stored must keep loading. A
  renamed or removed field needs a fallback for old documents, and a new
  required field needs a default when it is missing.
