# NewsHertz API · Supabase

Backend Java 21 / Spring Boot 3.5, Spring Security, JDBC/PostgreSQL e Flyway.

- Contas com email/senha BCrypt, JWT e refresh rotativo, logout e revogação.
- Senha mínima de 8 caracteres e recuperação SMTP com token de uso único.
- Google via Supabase Auth, validado no servidor; vínculos explícitos entre contas.
- Feed com filtros, paginação por cursor, busca e conteúdo editorial/RSS.
- Preferências, salvos, progresso, estatísticas, alertas e outbox transacional.
- Schema privado com RLS, índices SQL versionados e pool de conexões.

Configure `backend/.env` usando `.env.example`. A configuração Firebase antiga foi
preservada em backup local apenas para exportar dados. O aplicativo não contém
credenciais PostgreSQL.

**[Configuração e migração completas](docs/SUPABASE.md)**

```powershell
mvn -f backend/pom.xml -DskipTests package
.\backend\scripts\start-local.ps1 -UseJar
```

Saúde: `/actuator/health`. Swagger: `/swagger-ui/index.html` quando
`API_DOCS_ENABLED=true`. Contrato: [API](../radar/docs/API.md).

Para Docker, `backend/compose.yaml` recebe a conexão Supabase pelo `.env`, sem
volumes de credenciais Google. `scripts/deploy-cloud-run.ps1` permite hospedar a
API em Cloud Run com banco Supabase; segredos ficam no Secret Manager.

Testes de integração usam PostgreSQL local `fionova_test`, nunca a base real.
Veja `docs/VALIDATION.md` para resultados e limites das verificações.

## Discloud

Na raiz do projeto, gere o ZIP do backend com:

```powershell
.\backend\scripts\package-discloud.ps1 -Subdomain appnewsai
```

O ZIP fica em `artifacts/discloud`. Para incluir o `backend/.env` já configurado,
use `-IncludeLocalEnv` e envie o ZIP privado apenas pelo painel da Discloud.
O app precisa de Java 21 ou superior. No painel, copie a URL HTTPS atribuída
e confirme `status: UP` em `/actuator/health`.

Use a URL exibida no painel para compilar o APK:

```powershell
.\radar\scripts\build-mobile-apks.ps1 -Mode hosted -ApiUrl 'https://appnewsai.discloud.app' -SupabaseConfigPath '.\radar\supabase.client.json'
```

Se a URL atribuída terminar em `.discloud.dev`, use esse domínio no comando.

## Coleta de notícias de tecnologia

Na Discloud e no ambiente local, defina `INGESTION_ENABLED=true` e
`TECH_FEEDS_ENABLED=true` no arquivo `.env`.
A coleta roda na inicialização e depois a cada 15 minutos por padrão
(`INGESTION_DELAY_MS`), com até 25 novos itens por fonte por ciclo.
Os itens recentes são agrupados pelas categorias do aplicativo e deduplicados
pela URL canônica. O catálogo publica manchetes com atribuição, link original
e uma descrição curta quando fornecida pelo feed.

O coletor automático usa os RSS do g1, da CNN Brasil e da Agência Brasil
(EBC) e os de TechCrunch, Ars Technica, WIRED, The Verge e MIT Technology
Review. Feed, destaques e busca só exibem matérias desses veículos
(`BrazilianPublishers` e `ForeignPublishers`).

Dos veículos de fora entram só notícias de empresas conhecidas (`Companies`),
com até 6 por fonte por ciclo. Título e sinopse são escritos em português na
coleta, com link para o original; sem `GEMINI_API_KEY` elas não são coletadas.
BBC, The Guardian, The New York Times e CNBC exigem licença e só entram com
`TECH_LICENSED_FEEDS_ENABLED=true`.

Cada matéria recebe as empresas citadas, que viram os filtros da página do
tópico. Em Big Techs, que também reúne bancos e fintechs, o filtro busca a
empresa em todos os tópicos.

Fontes cadastradas pelo endpoint de administração continuam usando
`RSS_ALLOWED_HOSTS` e o fluxo de revisão editorial.

### Leitura e idiomas

O leitor mostra o texto completo quando existe um corpo editorial ou um feed
autorizado fornece o conteúdo integral. Para um feed com permissão de
republicação, habilite `allowFullText` ao cadastrar a fonte. O coletor usa o
conteúdo publicado no próprio RSS e mantém a atribuição à fonte. Quando o item
ainda estiver no feed, uma nova coleta preenche o corpo de matérias importadas
anteriormente que só tinham sinopse. Matérias sem texto integral disponibilizado
continuam exibindo a sinopse e as fontes.

Os comentários ficam vinculados à matéria e à conta que os publicou. Em bancos
gerenciados pelo Flyway, a tabela é criada na inicialização da API. Para bancos
configurados manualmente pelo SQL Editor, reaplique `supabase/schema.sql`.

A tradução de matérias usa a API do Gemini. Configure `GEMINI_API_KEY` no
ambiente da API. Para trocar o modelo, defina `GEMINI_TRANSLATION_MODEL`. O app guarda a preferência localmente em Perfil.

## App Store: conta, moderação e páginas legais

| Rota | Quem | Resposta |
| --- | --- | --- |
| `DELETE /v1/me` | conta ou sessão anônima | 204. Apaga a conta e todos os dados dela numa transação (sessões, salvos, leituras, alertas, push, comentários, curtidas, denúncias, bloqueios, lista de espera) e invalida o token na hora. |
| `POST /v1/articles/{articleId}/comments/{commentId}/report` | conta | 204. Corpo `{"reason":"spam\|ofensivo\|assedio\|outro","details":"opcional, até 500"}`. Idempotente; denunciar o próprio comentário dá 400. Com 3 denúncias distintas o comentário fica oculto até a revisão. |
| `POST /v1/articles/{articleId}/comments/{commentId}/block-author` | conta | 204. Idempotente; bloquear a si mesmo dá 400. |
| `GET /v1/me/blocks` | autenticado | `[{"id":"...","name":"..."}]` |
| `DELETE /v1/me/blocks/{userId}` | autenticado | 204 (idempotente). |
| `GET /v1/admin/comment-reports` | ADMIN | Denúncias abertas agrupadas por comentário. |
| `POST /v1/admin/comments/{commentId}/hide` · `/restore` · `DELETE /v1/admin/comments/{commentId}` | ADMIN | 204 (404 se o comentário não existe). Restaurar encerra as denúncias. |
| `GET /privacidade` · `/termos` · `/suporte` | público | HTML (pt-BR) servido de `src/main/resources/legal`. |

A listagem de comentários esconde os ocultos pela moderação, os de quem o leitor bloqueou ou
de quem bloqueou o leitor e os que o leitor denunciou. Comentários com termos proibidos
(`content/CommentFilter.java`) são recusados com 422 `comment_not_allowed`. Exclusão de conta,
denúncia e bloqueio entram no mesmo limite por IP das rotas de autenticação (`AUTH_RATE_LIMIT`).

`SUPABASE_SERVICE_ROLE_KEY` (opcional, secreta, só no servidor): com ela, excluir uma conta com
login Google/Apple também apaga o usuário no Supabase Auth
(`DELETE {SUPABASE_URL}/auth/v1/admin/users/{id}`). Falhas ali são só registradas em log. Vínculos
sociais criados antes desta versão guardavam apenas o hash do id; o id passa a ser gravado no
próximo login social. Até lá, a exclusão desses vínculos no Supabase é manual (o log avisa).

| `GET /v1/community/posts?feed=all\|following&before=` | Bearer | Publicações da Comunidade, 20 por página. |
| `POST /v1/community/posts` | conta | `{body, parentId?, photos?}`. Até 500 caracteres e 6 por minuto (429). `photos`: até 4 imagens JPG ou PNG em Base64, 4 MB cada e 40 por dia; com foto o texto é opcional. Resposta só a publicação principal. |
| `GET /v1/community/articles/{id}/posts?before=` | Bearer | O que estão falando da matéria: `{items, nextCursor, total}`. 404 se ela não existe, não foi confirmada ou ainda não saiu. |
| `GET /v1/community/images/{id}` | aberto | Foto da publicação em JPEG (até 1280 px, sem metadados). 404 se a publicação foi ocultada. |
| `GET\|DELETE /v1/community/posts/{id}` | Bearer | Uma publicação; só quem escreveu apaga. |
| `GET /v1/community/posts/{id}/replies?after=` | Bearer | Respostas, da mais antiga para a mais nova. |
| `PUT\|DELETE /v1/community/posts/{id}/like` | conta | `{likeCount, liked}`. |
| `POST /v1/community/posts/{id}/report` | conta | `{reason}`. Com 3 denúncias a publicação é ocultada até a revisão. |
| `GET /v1/community/users?q=` | conta | `{items}`: até 20 pessoas pelo começo do nome ou do @ (com `@`, só pelo @); a partir de 2 letras. |
| `GET /v1/community/users/{id}` e `/posts` | Bearer | Perfil público e publicações da pessoa. |
| `PUT\|DELETE /v1/community/users/{id}/follow` | conta | `{followers, followedByMe}`. |
| `POST /v1/community/users/{id}/block` | conta | Mesmo bloqueio dos comentários; desfaz o seguir nos dois sentidos. |
| `GET /v1/admin/community/reports` | ADMIN | Denúncias abertas da Comunidade. |
| `POST /v1/admin/community/posts/{id}/hide\|restore`, `DELETE /v1/admin/community/posts/{id}` | ADMIN | Moderação. |

### Matéria em debate

`POST /v1/community/posts` aceita `articleId`, só na publicação principal (com `parentId` dá 400) e só de
matéria confirmada e no ar (senão 404). O texto ou a foto continuam obrigatórios. A publicação volta com
`article: {id, title, category, publisher, imageUrl?, imageFallbackUrl?, publishedAt}`; o campo não vem
quando não há matéria ou quando ela saiu do ar.

### Avisos da Comunidade

Respostas, curtidas e novos seguidores entram em `GET /v1/me/alerts`, junto dos alertas de notícias, e são
marcados como lidos na mesma rota (`POST /v1/me/alerts/read`).

| `type` | Abre | Campos |
| --- | --- | --- |
| `community_reply` | publicação | `postId` (a principal), `replyId`, `userId` |
| `community_like` | publicação | `postId`, `replyId?` (curtiram uma resposta), `userId` (a curtida mais recente). Uma publicação gera um aviso só: "Ana e mais 2 pessoas curtiram…" |
| `community_follow` | perfil | `userId` |

O aviso some se a pessoa descurtir, deixar de seguir, apagar a resposta, for bloqueada ou for moderada.
O push sai a cada 30 s (`COMMUNITY_PUSH_DELAY_MS`), no máximo 3 por rodada e o resto num resumo, espera o
horário silencioso e respeita `communityAlerts` em `/v1/me/prefs` (ausente mantém o valor; o padrão é ligado).
Vai por Web Push (`WEB_PUSH_*`) e, para o app nativo, pelo webhook (`PUSH_WEBHOOK_*`). A mensagem do Web Push
traz `title`, `body`, `tag` e os campos acima.

## Briefing do Bip

Um áudio por dia com as principais notícias das últimas 24 horas nos temas da pessoa: 3 no grátis e 8 no Pro.
Não gasta a cota da áudio-notícia. Cada matéria é narrada uma vez e o trecho serve a todos os briefings do
dia, então o custo da voz cresce com o número de matérias, não de leitores. A cota do Gemini é a mesma da
áudio-notícia.

| Rota | Quem | Resposta |
| --- | --- | --- |
| `GET /v1/me/briefing` | Bearer | Situação do briefing de hoje, sem gerar nada. |
| `POST /v1/me/briefing` | conta | Pede o briefing (o app chama ao tocar em ouvir) e depois consulta o `GET` até `ready`. |
| `GET /v1/briefings/{id}/audio.wav` | aberto | O WAV, com suporte a Range. O endereço vem em `url`. |

Resposta: `{status, day, plan, stories, url?, durationSeconds?, chapters: [{articleId, title, category, imageUrl?, startSeconds}]}`.
`status`: `none`, `generating`, `ready`, `failed` (peça de novo depois de 2 minutos), `empty` (sem notícia nova
nos temas) ou `unavailable` (sem `GEMINI_API_KEY`).

Quem ouviu algum briefing nos últimos 7 dias tem o próximo preparado 15 minutos antes do primeiro horário de
`digestTimes` e recebe um alerta `digest` e um push com `open: "briefing"`. Sem horário de resumo, não há preparo
nem aviso. `BRIEFING_MORNING_ENABLED=false` desliga o preparo.
