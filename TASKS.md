# Tarefas para publicar o NewsHertz na App Store

O código já está pronto para a revisão da Apple (PR #3). Falta configurar contas e serviços, e tudo isso se faz **pelo navegador, sem Mac**.
Detalhes de cada exigência e o texto pronto para a revisão estão em [`radar/docs/APP_STORE.md`](radar/docs/APP_STORE.md).

## Já feito no código

- [x] Excluir conta dentro do app (Perfil > "Excluir conta"), apagando tudo no servidor
- [x] Login com a Apple pela folha nativa do iPhone
- [x] Páginas de Privacidade, Termos e Suporte (`/privacidade`, `/termos`, `/suporte`)
- [x] Permissão antes de usar IA (narração e tradução com o Gemini)
- [x] Só o pedido nativo de avaliação da Apple, depois da 3ª matéria lida
- [x] Moderação de comentários: filtro, denúncia, bloqueio e rotas de admin
- [x] Telas de desenvolvimento escondidas no build de loja
- [x] Selo "Em breve" da Comunidade trocado por "Lista de espera"
- [x] `Info.plist` ajustado (criptografia declarada, sem push remoto)
- [x] Sign in with Apple ligado no projeto do Xcode (não precisa abrir o Xcode)
- [x] Workflow que compila num Mac do GitHub e envia para o TestFlight (modo `app-store`)

## 1. Antes do merge

- [ ] **Discloud:** colocar `SUPABASE_SERVICE_ROLE_KEY` no `.env`. É a chave *service_role* do Supabase, em Project Settings > API. Sem ela, quem exclui a conta continua no Supabase Auth.
- [ ] **Revisar e fazer o merge do PR #3.** O deploy na `main` roda a migration `V7__comment_moderation.sql`.

## 2. Contas da Apple

- [ ] **Apple Developer > Identifiers > `app.radar.radar`:** marcar **Sign In with Apple** e salvar.
- [ ] **Apple Developer > Membership details:** copiar o **Team ID** (10 caracteres).
- [ ] **App Store Connect > Apps > "+":** criar o app, se ainda não existir. Plataforma iOS, bundle id `app.radar.radar`, SKU `newshertz`.
- [ ] **App Store Connect > Users and Access > Integrations > App Store Connect API > Team Keys > "+":** criar uma chave com acesso **Admin**. Baixar o `.p8` (a Apple só deixa baixar uma vez) e anotar o **Key ID** e o **Issuer ID**.

## 3. Supabase

- [ ] **Authentication > Providers > Apple:** ativar e colocar `app.radar.radar` em **Client IDs**. O "Secret Key" não é necessário para o login no iPhone.

## 4. GitHub (Settings > Secrets and variables > Actions)

- [ ] Secret `APP_STORE_CONNECT_KEY_ID`: o Key ID da chave
- [ ] Secret `APP_STORE_CONNECT_ISSUER_ID`: o Issuer ID
- [ ] Secret `APP_STORE_CONNECT_KEY_P8`: o texto inteiro do `.p8`, de `-----BEGIN PRIVATE KEY-----` até `-----END PRIVATE KEY-----`
- [ ] Variável `APPLE_TEAM_ID`: o Team ID
- [ ] Conferir se já existem as variáveis `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `GOOGLE_IOS_CLIENT_ID` e `GOOGLE_WEB_CLIENT_ID`

## 5. Primeiro build no TestFlight

- [ ] **Actions > Build iPhone IPA > Run workflow**, com `export_method = app-store`, `api_url` vazio e `runner = macos-26`.
  Esse modo ainda não rodou nenhuma vez. Se falhar, o log do run mostra o motivo.
- [ ] Esperar o processamento da Apple (5 a 30 min) e instalar pelo app **TestFlight**.
- [ ] Testar num **iPhone** e num **iPad**, em retrato, paisagem e Split View: login (email, Apple e Google), feed, matéria, áudio, comentários, excluir conta.

## 6. Ficha do app no App Store Connect

- [ ] **Privacy Policy URL:** `https://appnewsai.discloud.app/privacidade`
- [ ] **Support URL:** `https://appnewsai.discloud.app/suporte`
- [ ] **App Privacy:** declarar como "Data Linked to You", com finalidade App Functionality e sem rastreamento:
  - nome e email
  - comentários e foto do perfil
  - User ID
  - interações e histórico de leitura
- [ ] **Prints:** iPhone 6,9" e iPad 13", tirados do app em uso (não da tela de login) e com dados fictícios. Não mostrar widgets nem Live Activities.
- [ ] **Conta de teste:** criar `review@<domínio>` com email e senha, fazer o onboarding, salvar 2 ou 3 matérias e comentar. Preencher em App Review Information e marcar "Sign-in required".
- [ ] **Notes da revisão:** colar o texto pronto da seção 4 do `APP_STORE.md`.
- [ ] Deixar o backend no ar durante toda a revisão.

## 7. Depois de publicar

- [ ] Olhar as denúncias de comentário todo dia (`GET /v1/admin/comment-reports`). Os termos prometem resposta em até 24 h.
- [ ] Olhar também as denúncias da Comunidade (`GET /v1/admin/community/reports`). Ainda não há tela no painel.
- [ ] Se o revisor apagar a conta de teste, recriá-la antes do próximo envio.
- [ ] Opcional: revogar o token da Apple ao excluir a conta (precisa da chave `.p8` do Sign in with Apple no backend).
