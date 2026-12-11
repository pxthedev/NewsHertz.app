# Envio para a App Store — checklist do NewsHertz

Revisão feita em 9 de dezembro de 2026 contra as [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) (versão de 16 de outubro de 2026).
O código já cobre os itens marcados como **feito**. Os itens **com vocês** são configurações que só a conta Apple Developer, o Supabase ou o App Store Connect permitem fazer.

> **Pausado em 11/12/2026.** Enquanto a conta da Apple não está pronta, duas partes ficam desligadas:
> - **Login com a Apple:** o botão some do app e o entitlement `com.apple.developer.applesignin` saiu do `Runner.entitlements`. Para religar, volte o entitlement e builde com `--dart-define=ENABLE_APPLE_SIGN_IN=true`.
> - **Envio ao TestFlight:** a opção `app-store` saiu do workflow "Build iPhone IPA". Para religar, volte `app-store` à lista `options` em `.github/workflows/ios-ipa.yml`.
>
> Sem o login com a Apple o app não passa na regra 4.8. Religue as duas antes de enviar para revisão.

## Situação por exigência

| Exigência | Regra | Situação |
|---|---|---|
| Excluir conta dentro do app | 5.1.1(v) | **Feito.** Perfil > "Excluir conta" e também em Perfil > Gerenciar conta. Confirmação e `DELETE /v1/me`, que apaga todos os dados no servidor. |
| Login com a Apple, funcional | 4.8 | **Feito no código** (folha nativa no iPhone, sem abrir o Safari). **Com vocês:** passos abaixo. |
| Política de Privacidade com link funcional | 5.1.1(i) | **Feito.** Página `/privacidade` no backend, com link em Perfil, no login/cadastro e no pedido de permissão de IA. |
| Termos de Uso | 5.1.1(i), EULA | **Feito.** Página `/termos`, com links em Perfil e no login/cadastro. |
| Contato publicado / suporte | 1.5, 1.2 | **Feito.** Página `/suporte` (use como "Support URL"). |
| IA só com permissão | 5.1.2(i) | **Feito.** Antes de narrar em áudio ou traduzir, o app pede permissão (Google Gemini). Pode ser desligado em Perfil > Recursos de IA. Ao Gemini vai só o texto público da matéria. |
| Avaliação só depois do uso real, sem tela própria | 5.6.1, 3.2.2(x) | **Feito.** A tela própria de estrelas foi removida. O app chama só o pedido nativo da Apple, uma vez, depois que a pessoa termina de ler a 3ª matéria. |
| Comentários com moderação | 1.2 | **Feito.** Filtro de termos ofensivos, denunciar comentário, bloquear usuário, lista de bloqueados em Perfil e rotas de moderação para admin. |
| Telas de desenvolvimento escondidas | 2.1, 2.3.1 | **Feito.** "PRÉVIAS (DEV)" só aparece em build de debug. |
| Permissões explicadas | 5.1.1(ii) | **Ok.** Só a galeria de fotos é usada (foto do perfil) e o texto `NSPhotoLibraryUsageDescription` explica o motivo. Câmera, localização e contatos não são usados. Se um dia usarem, é preciso adicionar o texto no `Info.plist`. |
| Funcionar no iPad | 2.4.1 | **Ok no código.** O app é Universal (`TARGETED_DEVICE_FAMILY = 1,2`) e já tem layout largo (feed em 2 colunas a partir de 900 pt, conteúdo limitado a 1120 pt, texto da matéria centralizado). **Com vocês:** testar no simulador de iPad (retrato, paisagem e Split View) e mandar prints de iPad 13". |
| Sem crashes | 2.1 | **Com vocês.** `flutter analyze`, os 73 testes do app e os 156 do backend passam. Falta rodar no iPhone e no iPad de verdade (TestFlight) antes de enviar. |
| Conta de teste | 2.1 | **Com vocês.** Passos abaixo. |
| Não ser "site empacotado" nem genérico | 4.2, 4.3 | **Ok.** App nativo em Flutter (não WebView) com notificações locais, áudio, Stories, comentários e tópicos. Nas notas de revisão, descreva o que é próprio do app (texto pronto abaixo). |
| Restaurar compras / preço e duração da assinatura | 3.1.1, 3.1.2 | **Ainda não se aplica** (não há pagamento). Requisitos para quando houver estão no fim deste arquivo. |
| Criptografia de exportação | — | **Feito.** `ITSAppUsesNonExemptEncryption = false` no `Info.plist`, para o App Store Connect não perguntar a cada envio. |

## 1. Login com a Apple (com vocês)

1. **Apple Developer > Certificates, IDs & Profiles > Identifiers > `app.radar.radar`**: marque **Sign In with Apple** e salve. Dá pra fazer pelo navegador, no Windows.
2. **Xcode: não precisa.** O `Runner.entitlements` já tem `com.apple.developer.applesignin`, e o `project.pbxproj` já aponta para ele (`CODE_SIGN_ENTITLEMENTS`) em Debug, Release e Profile. No build de loja (seção 4.1), a assinatura automática também liga a capability no App ID se ela faltar.
3. **Supabase > Authentication > Providers > Apple**: ative o provedor e, em **Client IDs**, coloque `app.radar.radar` (o bundle id). Para o login nativo do iPhone não é preciso o "Secret Key". Ele só é necessário para o login Apple na web e no Android.
4. Teste num iPhone de verdade, pelo TestFlight. No simulador, a folha da Apple às vezes falha sem motivo.

A Apple só envia o nome da pessoa no **primeiro** login. O app grava esse nome no Supabase, e é dele que o backend tira o nome da conta.

## 2. Servidor (com vocês)

- No `.env` da Discloud, defina `SUPABASE_SERVICE_ROLE_KEY` (chave *service_role* do Supabase, secreta, só no servidor). Sem ela, a exclusão de conta apaga tudo do nosso banco, mas o usuário fica no Supabase Auth e precisa ser apagado à mão no painel.
- Os termos prometem analisar denúncias em até 24 h. Alguém precisa olhar `GET /v1/admin/comment-reports` (com uma conta admin) todo dia. Ainda não há tela no painel para isso.
- A página de privacidade cita a Resend como envio de email. Se a produção usa outro provedor (SMTP), ajuste `backend/src/main/resources/legal/privacidade.html`.

## 3. Conta de teste para a revisão (com vocês)

1. No app de produção, crie uma conta com email e senha. Ex.: `review@<seu-dominio>`. Não use conta admin nem a conta de vocês.
2. Faça o onboarding, salve 2 ou 3 matérias e deixe um comentário, para o revisor ver o app em uso.
3. No App Store Connect > App Review Information, preencha usuário e senha e marque "Sign-in required".
4. Deixe o backend no ar durante toda a revisão (regra 2.1). A Apple também testa a exclusão de conta. Se o revisor apagar essa conta, recrie-a antes de enviar a próxima versão.

## 4. App Store Connect

- **Privacy Policy URL:** `https://appnewsai.discloud.app/privacidade`
- **Support URL:** `https://appnewsai.discloud.app/suporte`
- **Termos (EULA):** dá para manter o EULA padrão da Apple, já citado nos nossos termos. Se quiserem, cole o link `https://appnewsai.discloud.app/termos` na descrição.
- **App Privacy (rótulos de privacidade):** declare como "Data Linked to You":
  - Contact Info: nome e email
  - User Content: comentários e foto do perfil
  - Identifiers: User ID
  - Usage Data: interações e histórico de leitura

  Finalidade: App Functionality. Não há rastreamento entre apps (sem ATT).
- **Prints:** iPhone 6,9" e **iPad 13"** (obrigatório porque o app roda no iPad). Use o app de verdade, não a tela de login (regra 2.3.3), e uma conta com dados fictícios.
- **Não anuncie** widgets nem Live Activities na descrição ou nos prints: o target `NewsWidget` ainda não faz parte do projeto Xcode, e anunciar algo que não existe é motivo de rejeição (2.3.1).
- **Build:** use o workflow da seção 4.1. Ele já passa os `--dart-define` de produção (`RADAR_API_URL`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` e os IDs do Google). Sem `RADAR_API_URL` o app abre com dados de demonstração.

### 4.1 Mandar para o TestFlight sem Mac

O workflow **Build iPhone IPA** (`.github/workflows/ios-ipa.yml`) tem o modo `app-store`. Ele compila num Mac do GitHub, assina com a assinatura automática da Apple e envia o build para o App Store Connect. Não precisa de `.p12` nem de perfil de provisionamento: com a chave da API, o Xcode do runner cria o certificado de distribuição e o perfil sozinho.

Configuração, uma vez só e toda pelo navegador:

1. **App Store Connect > Apps > "+" > Novo app**, se o app ainda não existir: plataforma iOS, bundle id `app.radar.radar`, SKU livre (ex.: `newshertz`).
2. **App Store Connect > Users and Access > Integrations > App Store Connect API > Team Keys > "+"**: crie a chave com acesso **Admin**. A assinatura automática na nuvem exige Admin. Baixe o `.p8`, porque a Apple só deixa baixar uma vez. Anote o **Key ID** e o **Issuer ID** que aparecem na página.
3. **Apple Developer > Membership details**: copie o **Team ID** (10 caracteres).
4. **GitHub > Settings > Secrets and variables > Actions**:
   - Secrets: `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID` e `APP_STORE_CONNECT_KEY_P8` (o texto inteiro do `.p8`, de `-----BEGIN PRIVATE KEY-----` até `-----END PRIVATE KEY-----`).
   - Variável: `APPLE_TEAM_ID`.
   - As variáveis `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `GOOGLE_IOS_CLIENT_ID` e `GOOGLE_WEB_CLIENT_ID` já são usadas pelos outros builds. O modo `app-store` para com erro se faltar o Supabase.

Para enviar: **Actions > Build iPhone IPA > Run workflow**, com `export_method = app-store` e `api_url` vazio (usa a Discloud). O número do build é o número do run, então cada envio já sobe a numeração. Depois do processamento da Apple (5 a 30 min), o build aparece no TestFlight. Instale pelo app TestFlight no iPhone e no iPad para fazer os testes da seção "Sem crashes".

O workflow só aparece em "Run workflow" quando estiver na `main`. Até o merge, rode pelo terminal: `gh workflow run ios-ipa.yml --ref appstore/conformidade-review -f export_method=app-store -f runner=macos-26`.

Nesse modo o widget da tela inicial **não entra** no app, de propósito (veja "Não anuncie widgets" acima).

### Texto sugerido para "Notes" (App Review)

> NewsHertz is a native Flutter app (not a web wrapper) that tracks tech news from 2,000+ sources and alerts readers before mainstream outlets. Features to review: personalized feed by topic, urgent local notifications, article audio narration and translation (both powered by Google Gemini and only enabled after the user grants permission in an in-app prompt; only public article text is sent, never personal data), shareable Story cards, and article comments with reporting, user blocking and content filtering.
> Sign in: use the demo account above, or Sign in with Apple / Google.
> Account deletion: Profile tab > "Excluir conta" (Delete account).
> AI permission can be changed in Profile > "Recursos de IA".

## 5. Quando houver assinatura (regras 3.1.1 e 3.1.2)

- Use **In-App Purchase (StoreKit)** para liberar qualquer recurso digital no iPhone. Link ou botão para pagar fora do app (Pix, site) é proibido no Brasil.
- O paywall precisa mostrar, antes da compra: nome da assinatura, **preço**, **duração** de cada período, o que a pessoa ganha, que a renovação é automática, e links para os **Termos** e a **Política de Privacidade**.
- Inclua um botão **"Restaurar compras"** visível no paywall e em Perfil.
- O período mínimo é de 7 dias, e a assinatura precisa valer em todos os aparelhos da pessoa.
- Se vender assinatura também pelo site/PWA, ela precisa existir como In-App Purchase no app (3.1.3(b)).
- Notificações, Live Activities e outros recursos do sistema não podem ficar só no pago (4.10).

## 6. Recomendações que não bloqueiam

- **Revogar o token da Apple ao excluir a conta.** A Apple recomenda chamar a API REST do Sign in with Apple (`/auth/revoke`) quando uma conta criada com a Apple é apagada. Hoje apagamos a conta no nosso banco e o usuário no Supabase, mas não revogamos o token na Apple. Para isso o backend precisa da chave `.p8` do Sign in with Apple.
- **"Comunidade"**: o selo "Em breve" virou "Lista de espera" no Perfil e na folha da Comunidade, para não parecer recurso inacabado (2.1).
- **`remote-notification`** foi retirado de `UIBackgroundModes`. O app não usa push remoto (APNs), só notificações locais. Se um dia houver push, volte com ele e adicione `aps-environment` no `Runner.entitlements`.
