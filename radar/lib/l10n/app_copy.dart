import 'package:material_ui/material_ui.dart';

import '../utils/format.dart' as format;

enum AppLanguage {
  portuguese('pt', 'Português', Locale('pt', 'BR')),
  english('en', 'English', Locale('en')),
  spanish('es', 'Español', Locale('es'));

  const AppLanguage(this.code, this.label, this.locale);
  final String code;
  final String label;
  final Locale locale;

  static AppLanguage fromCode(String? code) =>
      values.where((language) => language.code == code).firstOrNull ??
      portuguese;
}

extension AppCopy on BuildContext {
  String tr(String text, [Map<String, Object?> values = const {}]) {
    final match = _translations[text];
    final localized = match == null
        ? text
        : switch (Localizations.maybeLocaleOf(this)?.languageCode) {
            'en' => match.$1,
            'es' => match.$2,
            _ => text,
          };
    if (values.isEmpty) return localized;
    return localized.replaceAllMapped(RegExp(r'\{(\w+)\}'),
        (slot) => values[slot[1]]?.toString() ?? slot[0]!);
  }

  String newsGreeting(String name, {DateTime? now}) {
    final hour = (now ?? DateTime.now()).hour;
    final greeting = tr(hour < 12
        ? 'Bom dia'
        : hour < 18
            ? 'Boa tarde'
            : 'Boa noite');
    return '$greeting, $name';
  }

  String newsTime(DateTime time, {DateTime? now}) {
    final today = now ?? DateTime.now();
    final age = today.difference(time);
    if (age.inMinutes < 1) return tr('agora');
    if (age.inMinutes < 60) return tr('há {n} min', {'n': age.inMinutes});
    if (format.isSameDay(time, today)) {
      return tr('há {n} h', {'n': age.inHours});
    }
    if (format.isSameDay(
        time, DateTime(today.year, today.month, today.day - 1))) {
      return tr('ontem às {time}', {
        'time': MaterialLocalizations.of(this)
            .formatTimeOfDay(TimeOfDay.fromDateTime(time))
      });
    }
    return MaterialLocalizations.of(this).formatShortDate(time);
  }
}

const _translations = <String, (String, String)>{
  'Agora': ('Now', 'Ahora'),
  'Explorar': ('Explore', 'Explorar'),
  'Salvos': ('Saved', 'Guardados'),
  'Perfil': ('Profile', 'Perfil'),
  'Idioma': ('Language', 'Idioma'),
  'Idioma do app': ('App language', 'Idioma de la app'),
  'Pra você': ('For you', 'Para ti'),
  'Urgente': ('Urgent', 'Urgente'),
  'Seguindo': ('Following', 'Siguiendo'),
  'Últimas': ('Latest', 'Últimas'),
  'Ver tudo': ('See all', 'Ver todo'),
  'Em alta agora': ('Trending now', 'En tendencia'),
  'Em alta hoje': ('Trending today', 'Tendencias de hoy'),
  'Buscar': ('Search', 'Buscar'),
  'Fechar': ('Close', 'Cerrar'),
  'Cancelar': ('Cancel', 'Cancelar'),
  'Continuar': ('Continue', 'Continuar'),
  'Começar': ('Get started', 'Comenzar'),
  'Entrar': ('Sign in', 'Iniciar sesión'),
  'Entrar no NewsHertz': (
    'Sign in to NewsHertz',
    'Iniciar sesión en NewsHertz'
  ),
  'Criar conta': ('Create account', 'Crear cuenta'),
  'Continuar com Google': ('Continue with Google', 'Continuar con Google'),
  'Continuar com Apple': ('Continue with Apple', 'Continuar con Apple'),
  'Sair da conta': ('Sign out', 'Cerrar sesión'),
  'Esqueci minha senha': ('Forgot my password', 'Olvidé mi contraseña'),
  'Senha': ('Password', 'Contraseña'),
  'Nome': ('Name', 'Nombre'),
  'Email': ('Email', 'Correo electrónico'),
  'Salvar': ('Save', 'Guardar'),
  'Compartilhar': ('Share', 'Compartir'),
  'Remover dos salvos': ('Remove from saved', 'Quitar de guardados'),
  'Voltar': ('Back', 'Atrás'),
  'Sinopse': ('Synopsis', 'Sinopsis'),
  'Assistir ao vídeo': ('Watch the video', 'Ver el video'),
  'Assistir no site: {name}': ('Watch on {name}', 'Ver en {name}'),
  'Tem vídeo': ('Has video', 'Tiene video'),
  'Esta matéria é em vídeo e não tem texto para leitura no app.': (
    'This story is a video and has no text to read in the app.',
    'Esta noticia es en video y no tiene texto para leer en la app.',
  ),
  'Ler matéria completa': ('Read full article', 'Leer el artículo completo'),
  'Recolher matéria': ('Collapse article', 'Contraer artículo'),
  'Matéria completa': ('Full article', 'Artículo completo'),
  'Fontes': ('Sources', 'Fuentes'),
  'Trecho disponível': ('Available excerpt', 'Fragmento disponible'),
  'Ler trecho disponível': (
    'Read available excerpt',
    'Leer fragmento disponible'
  ),
  'Fechar trecho': ('Close excerpt', 'Cerrar fragmento'),
  'A fonte disponibilizou apenas um trecho.': (
    'The publisher supplied an excerpt.',
    'El medio proporcionó un fragmento.',
  ),
  'O texto completo não está disponível no app.': (
    'The full text is unavailable in the app.',
    'El texto completo no está disponible en la app.'
  ),
  'Carregando o texto…': ('Loading the article…', 'Cargando el artículo…'),
  'Texto adaptado e traduzido.': (
    'Text adapted and translated.',
    'Texto adaptado y traducido.'
  ),
  'Texto adaptado para leitura.': (
    'Text adapted for reading.',
    'Texto adaptado para la lectura.'
  ),
  'Comentários': ('Comments', 'Comentarios'),
  'Curtir': ('Like', 'Me gusta'),
  'Descurtir': ('Unlike', 'Quitar Me gusta'),
  'Responder': ('Reply', 'Responder'),
  'Sua resposta': ('Your reply', 'Tu respuesta'),
  'Publicar resposta': ('Post reply', 'Publicar respuesta'),
  'Ver respostas ({n})': ('View replies ({n})', 'Ver respuestas ({n})'),
  'Ocultar respostas': ('Hide replies', 'Ocultar respuestas'),
  'Ver mais respostas': ('Load more replies', 'Ver más respuestas'),
  'As respostas também serão excluídas.': (
    'Replies will also be deleted.',
    'También se eliminarán las respuestas.'
  ),
  'Não foi possível carregar as respostas.': (
    'Could not load replies.',
    'No se pudieron cargar las respuestas.'
  ),
  'Não foi possível atualizar a curtida.': (
    'Could not update the like.',
    'No se pudo actualizar el Me gusta.'
  ),
  'O que você achou da notícia?': (
    'What did you think of the story?',
    '¿Qué te pareció la noticia?'
  ),
  'Entre com uma conta para comentar.': (
    'Sign in to comment.',
    'Inicia sesión para comentar.'
  ),
  'Publicar comentário': ('Post comment', 'Publicar comentario'),
  'Ainda não há comentários.': (
    'No comments yet.',
    'Todavía no hay comentarios.'
  ),
  'Ver mais comentários': ('Load more comments', 'Ver más comentarios'),
  'Comece a conversa: conte o que achou da notícia.': (
    'Start the conversation: share what you thought of the story.',
    'Empieza la conversación: cuenta qué te pareció la noticia.'
  ),
  'Fonte': ('Source', 'Fuente'),
  'Mais {n} fontes': ('{n} more sources', '{n} fuentes más'),
  'Ver todas as fontes': ('See all sources', 'Ver todas las fuentes'),
  'Abrir {name}': ('Open {name}', 'Abrir {name}'),
  'Confirmada': ('Confirmed', 'Confirmada'),
  'Não confirmada': ('Unconfirmed', 'Sin confirmar'),
  'Leitor': ('Reader', 'Lector'),
  'Excluir': ('Delete', 'Eliminar'),
  'Excluir comentário': ('Delete comment', 'Eliminar comentario'),
  'Excluir comentário?': ('Delete this comment?', '¿Eliminar este comentario?'),
  'Não foi possível carregar os comentários.': (
    'Could not load comments.',
    'No se pudieron cargar los comentarios.'
  ),
  'Não foi possível publicar o comentário.': (
    'Could not post your comment.',
    'No se pudo publicar el comentario.'
  ),
  'Não foi possível excluir o comentário.': (
    'Could not delete the comment.',
    'No se pudo eliminar el comentario.'
  ),
  'Traduzindo…': ('Translating…', 'Traduciendo…'),
  'Tradução indisponível. Exibindo o original.': (
    'Translation unavailable. Showing the original.',
    'Traducción no disponible. Se muestra el original.',
  ),
  'Tentar de novo': ('Try again', 'Intentar de nuevo'),
  'Abrir no navegador': ('Open in browser', 'Abrir en el navegador'),
  'Texto publicado por {name}.': (
    'Text published by {name}.',
    'Texto publicado por {name}.',
  ),
  'Ler depois': ('Read later', 'Leer más tarde'),
  'Lidos': ('Read', 'Leídos'),
  'Alertas': ('Alerts', 'Alertas'),
  'NOTIFICAÇÕES': ('NOTIFICATIONS', 'NOTIFICACIONES'),
  'CONTA': ('ACCOUNT', 'CUENTA'),
  'Gerenciar conta': ('Manage account', 'Gestionar cuenta'),
  'Entrar ou criar conta': (
    'Sign in or create an account',
    'Iniciar sesión o crear una cuenta'
  ),
  'Tópicos seguidos': ('Followed topics', 'Temas seguidos'),
  'Comunidade': ('Community', 'Comunidad'),
  'Em breve': ('Coming soon', 'Próximamente'),
  'Lista de espera': ('Waitlist', 'Lista de espera'),
  'Fundador nº {n}': ('Founder #{n}', 'Fundador n.º {n}'),
  'Configurações': ('Settings', 'Configuración'),
  'Mais opções': ('More options', 'Más opciones'),
  'Urgentes': ('Urgent alerts', 'Alertas urgentes'),
  'Lembrete da sequência': ('Streak reminder', 'Recordatorio de racha'),
  'Resumo 8h e 19h': ('Digest at 8 am and 7 pm', 'Resumen a las 8 y 19 h'),
  'Rumores não confirmados': ('Unconfirmed rumors', 'Rumores sin confirmar'),
  'Desfazer': ('Undo', 'Deshacer'),
  'Copiar link': ('Copy link', 'Copiar enlace'),
  'Primeiro no Brasil': ('First in Brazil', 'Primero en Brasil'),
  'Possível furo': ('Possible scoop', 'Posible primicia'),
  'não confirmado': ('unconfirmed', 'sin confirmar'),
  'Ao vivo': ('Live', 'En directo'),
  'Escolher tópicos': ('Choose topics', 'Elegir temas'),
  'Sua vantagem': ('Your lead', 'Tu ventaja'),
  'Você está em dia.': ('You’re all caught up.', 'Estás al día.'),
  'Atualizando…': ('Updating…', 'Actualizando…'),
  'Sua semana': ('Your week', 'Tu semana'),
  'Arquivar': ('Archive', 'Archivar'),
  'Editar tópicos': ('Edit topics', 'Editar temas'),
  'Notícias': ('News', 'Noticias'),
  'Tudo': ('All', 'Todo'),
  'Marcar tudo como lido': ('Mark all as read', 'Marcar todo como leído'),
  'Escolha seus interesses': ('Choose your interests', 'Elige tus intereses'),
  'Mostrar senha': ('Show password', 'Mostrar contraseña'),
  'Ocultar senha': ('Hide password', 'Ocultar contraseña'),
  'Confirmar senha': ('Confirm password', 'Confirmar contraseña'),
  'Recuperar senha': ('Reset password', 'Recuperar contraseña'),
  'NOTÍCIAS DE TECNOLOGIA': ('TECHNOLOGY NEWS', 'NOTICIAS DE TECNOLOGÍA'),
  'Sua conta': ('Your account', 'Tu cuenta'),
  'Criar sua conta': ('Create your account', 'Crea tu cuenta'),
  'Criar nova senha': ('Create a new password', 'Crear una contraseña nueva'),
  'Informe seu nome.': ('Enter your name.', 'Introduce tu nombre.'),
  'Informe um email válido.': (
    'Enter a valid email address.',
    'Introduce un correo válido.'
  ),
  'Informe sua senha.': ('Enter your password.', 'Introduce tu contraseña.'),
  'Use pelo menos 8 caracteres.': (
    'Use at least 8 characters.',
    'Usa al menos 8 caracteres.'
  ),
  'As senhas não coincidem.': (
    'Passwords do not match.',
    'Las contraseñas no coinciden.'
  ),
  'Vincular Google': ('Link Google', 'Vincular Google'),
  'Vincular Apple': ('Link Apple', 'Vincular Apple'),
  'PRÉVIAS (DEV)': ('PREVIEWS (DEV)', 'VISTAS PREVIAS (DEV)'),
  'Telas fora do app e pop-ups': (
    'System screens and pop-ups',
    'Pantallas del sistema y ventanas emergentes'
  ),
  'Refazer onboarding': ('Restart setup', 'Reiniciar configuración'),
  'Segurança': ('Security', 'Seguridad'),
  'Inteligência Artificial': (
    'Artificial Intelligence',
    'Inteligencia artificial'
  ),
  'Programação': ('Programming', 'Programación'),
  'Regulação': ('Regulation', 'Regulación'),
  'Espaço': ('Space', 'Espacio'),
  'Cripto': ('Crypto', 'Cripto'),
  'Tecnologia': ('Technology', 'Tecnología'),
  'Área de dados': ('Data and analytics', 'Datos y analítica'),
  'Análise de dados, SQL, BI, engenharia de dados e carreira.': (
    'Data analysis, SQL, BI, data engineering, and careers.',
    'Análisis de datos, SQL, BI, ingeniería de datos y carreras.',
  ),
  'Não foi possível carregar a publicação.': (
    'Could not load the publisher’s article.',
    'No se pudo cargar la publicación.'
  ),
  'Você pode tentar abrir o texto original.': (
    'You can try reading the original.',
    'Puedes intentar leer el original.'
  ),
  'Ver original': ('View original', 'Ver original'),
  'Ver traduzida': ('View translation', 'Ver traducción'),
  'Abrir no site': ('Open on the website', 'Abrir en el sitio'),
  'Traduzir página': ('Translate page', 'Traducir página'),
  'Publicado por {name}': ('Published by {name}', 'Publicado por {name}'),
  'Confirmado por {n} fontes · detectado às {time}': (
    'Confirmed by {n} sources · detected at {time}',
    'Confirmado por {n} fuentes · detectado a las {time}'
  ),
  'Rumor não confirmado · {n} fonte(s) até agora': (
    'Unconfirmed rumor · {n} source(s) so far',
    'Rumor sin confirmar · {n} fuente(s) hasta ahora'
  ),
  'Você soube {n} min antes da imprensa BR': (
    'You heard {n} min before the Brazilian press',
    'Te enteraste {n} min antes que la prensa brasileña'
  ),
  'Bom dia': ('Good morning', 'Buenos días'),
  'Boa tarde': ('Good afternoon', 'Buenas tardes'),
  'Boa noite': ('Good evening', 'Buenas noches'),
  'agora': ('now', 'ahora'),
  'há {n} min': ('{n} min ago', 'hace {n} min'),
  'há {n} h': ('{n} h ago', 'hace {n} h'),
  'ontem às {time}': ('yesterday at {time}', 'ayer a las {time}'),
  '{n} furo desde ontem à noite': (
    '{n} scoop since last night',
    '{n} primicia desde anoche'
  ),
  '{n} furos desde ontem à noite': (
    '{n} scoops since last night',
    '{n} primicias desde anoche'
  ),
  '{n} novas': ('{n} new', '{n} nuevas'),
  '{n} fontes · {min} min': (
    '{n} sources · {min} min',
    '{n} fuentes · {min} min'
  ),
  '{n} matérias': ('{n} articles', '{n} artículos'),
  '{n} matéria': ('{n} article', '{n} artículo'),
  '{n} hoje': ('{n} today', '{n} hoy'),
  '{n} min de leitura': ('{n} min read', '{n} min de lectura'),
  '{n} min restantes': ('{n} min left', '{n} min restantes'),
  '{n} dias': ('{n} days', '{n} días'),
  'Leitor desde {date}': ('Reader since {date}', 'Lector desde {date}'),
  'Nada encontrado pra “{query}”': (
    'Nothing found for “{query}”',
    'No se encontraron resultados para «{query}»'
  ),
  'Confira a conexão e tente de novo.': (
    'Check your connection and try again.',
    'Comprueba la conexión e inténtalo de nuevo.'
  ),
  'Puxe pra tentar de novo.': (
    'Pull to try again.',
    'Desliza hacia abajo para reintentar.'
  ),
  'Sem conexão. Mostrando as últimas notícias salvas.': (
    'Offline. Showing the latest saved news.',
    'Sin conexión. Mostrando las últimas noticias guardadas.'
  ),
  'Sem conexão. Tentando de novo…': (
    'Offline. Trying again…',
    'Sin conexión. Reintentando…'
  ),
  'O NewsHertz está demorando para responder. Tentando de novo…': (
    'NewsHertz is taking a while to respond. Trying again…',
    'NewsHertz está tardando en responder. Reintentando…'
  ),
  'O NewsHertz está demorando para responder. Mostrando as últimas notícias salvas.':
      (
    'NewsHertz is taking a while to respond. Showing the latest saved news.',
    'NewsHertz está tardando en responder. Mostrando las últimas noticias guardadas.'
  ),
  'Essa matéria saiu do ar': (
    'This article is unavailable',
    'Este artículo no está disponible'
  ),
  'Volte pro feed pra ver as últimas notícias.': (
    'Return to the feed for the latest news.',
    'Vuelve al feed para ver las últimas noticias.'
  ),
  'Nada por aqui ainda': ('Nothing here yet', 'Aún no hay nada aquí'),
  'Nada novo por aqui': ('Nothing new here', 'No hay novedades'),
  'Puxe o feed pra atualizar.': (
    'Pull to refresh the feed.',
    'Desliza para actualizar el feed.'
  ),
  'A IA avisa assim que surgir algo confirmado.': (
    'We’ll alert you when there’s a confirmed story.',
    'Te avisaremos cuando haya una noticia confirmada.'
  ),
  'Pessoas em destaque': ('People in the news', 'Personas destacadas'),
  'Ver ranking': ('See ranking', 'Ver ranking'),
  'Buscar empresas, pessoas e tópicos': (
    'Search companies, people and topics',
    'Buscar empresas, personas y temas'
  ),
  'Empresas, pessoas e tópicos': (
    'Companies, people, and topics',
    'Empresas, personas y temas'
  ),
  'Matérias': ('Articles', 'Artículos'),
  'Tópicos': ('Topics', 'Temas'),
  'Pessoas': ('People', 'Personas'),
  'Buscas recentes': ('Recent searches', 'Búsquedas recientes'),
  'Limpar': ('Clear', 'Borrar'),
  'Tente o nome de uma empresa, pessoa ou tópico.': (
    'Try a company, person, or topic.',
    'Prueba con una empresa, persona o tema.'
  ),
  'Tudo em dia': ('All caught up', 'Todo al día'),
  'Marcar como lidos': ('Mark as read', 'Marcar como leídos'),
  'Compartilhar furo': ('Share article', 'Compartir artículo'),
  'Ouvir': ('Listen', 'Escuchar'),
  'Pausar': ('Pause', 'Pausar'),
  'Fechar áudio': ('Close audio', 'Cerrar audio'),
  'Áudio-notícia': ('Audio story', 'Noticia en audio'),
  'Preparando o áudio…': ('Preparing the audio…', 'Preparando el audio…'),
  'A IA está narrando a matéria inteira. Pode levar alguns minutos.': (
    'AI is narrating the whole story. It may take a few minutes.',
    'La IA está narrando la noticia completa. Puede tardar unos minutos.'
  ),
  'Não encontramos o texto completo desta matéria para narrar.': (
    'We could not find the full text of this story to narrate.',
    'No encontramos el texto completo de esta noticia para narrar.'
  ),
  'Áudio indisponível para esta matéria.': (
    'Audio is not available for this story.',
    'Audio no disponible para esta noticia.'
  ),
  'Não deu para gerar o áudio.': (
    'Could not create the audio.',
    'No se pudo crear el audio.'
  ),
  'Playlist': (
    'Playlist',
    'Playlist',
  ),
  'Salvar na playlist': (
    'Save to playlist',
    'Guardar en la playlist',
  ),
  'Remover da playlist': (
    'Remove from playlist',
    'Quitar de la playlist',
  ),
  'Áudio salvo na playlist': (
    'Audio saved to playlist',
    'Audio guardado en la playlist',
  ),
  'Áudio removido da playlist': (
    'Audio removed from playlist',
    'Audio quitado de la playlist',
  ),
  'Monte sua playlist de notícias': (
    'Build your news playlist',
    'Crea tu playlist de noticias',
  ),
  'Abra uma matéria, toque em Ouvir e salve o áudio na playlist. Ele é narrado uma vez e fica guardado aqui.': (
    'Open a story, tap Listen and save the audio to your playlist. It is narrated once and stays here.',
    'Abre una noticia, toca Escuchar y guarda el audio en la playlist. Se narra una vez y queda guardado aquí.',
  ),
  'Tocar tudo': (
    'Play all',
    'Reproducir todo',
  ),
  'Tocando agora': (
    'Now playing',
    'Reproduciendo ahora',
  ),
  'Não deu para tocar': (
    'Could not play',
    'No se pudo reproducir',
  ),
  'Áudio anterior': (
    'Previous audio',
    'Audio anterior',
  ),
  'Próximo áudio': (
    'Next audio',
    'Audio siguiente',
  ),
  'Narrando… fica pronto em instantes': (
    'Narrating… it will be ready shortly',
    'Narrando… estará listo en breve',
  ),
  'Sem o texto completo. Abra a matéria e toque em Ouvir.': (
    'Full text missing. Open the story and tap Listen.',
    'Falta el texto completo. Abre la noticia y toca Escuchar.',
  ),
  'A narração falhou. Toque para tentar de novo.': (
    'Narration failed. Tap to try again.',
    'La narración falló. Toca para reintentar.',
  ),
  '{n} áudio': (
    '{n} audio',
    '{n} audio',
  ),
  '{n} áudios': (
    '{n} audios',
    '{n} audios',
  ),
  '{n} min para ouvir': (
    '{n} min of listening',
    '{n} min para escuchar',
  ),
  'Voltar 10 segundos': ('Back 10 seconds', 'Retroceder 10 segundos'),
  'Avançar 10 segundos': ('Forward 10 seconds', 'Avanzar 10 segundos'),
  'Compartilhar nos Stories': ('Share to Stories', 'Compartir en Stories'),
  'Foto': ('Photo', 'Foto'),
  'Números': ('Numbers', 'Números'),
  'Sticker': ('Sticker', 'Sticker'),
  'Modelo {nome}': ('{nome} template', 'Plantilla {nome}'),
  'Vai como sticker: ponha sua foto por baixo no Instagram.': (
    'Goes as a sticker: put your own photo under it on Instagram.',
    'Va como sticker: pon tu foto debajo en Instagram.'
  ),
  'Sem conexão para este modelo': (
    'No connection for this template',
    'Sin conexión para esta plantilla'
  ),
  'Compartilhar como post': ('Share as a post', 'Compartir como publicación'),
  'Compartilhar imagem': ('Share image', 'Compartir imagen'),
  'Gerando imagem…': ('Creating image…', 'Creando imagen…'),
  'Painel enviado pros Stories': ('Sent to Stories', 'Enviado a Stories'),
  'Imagem pronta pros Stories': (
    'Image ready for Stories',
    'Imagen lista para Stories'
  ),
  'Link copiado': ('Link copied', 'Enlace copiado'),
  'Agora não': ('Not now', 'Ahora no'),
  'Curtindo o NewsHertz?': ('Enjoying NewsHertz?', '¿Te gusta NewsHertz?'),
  'Comunidade NewsHertz': ('NewsHertz community', 'Comunidad NewsHertz'),
  'URGENTE · AGORA': ('BREAKING · NOW', 'URGENTE · AHORA'),
  'Voltar para entrar': ('Back to sign in', 'Volver a iniciar sesión'),
  'ou': ('or', 'o'),
  'Já tenho conta': ('I already have an account', 'Ya tengo una cuenta'),
  'Tecnologia, antes de todo mundo.': (
    'Technology news before everyone else.',
    'Tecnología antes que nadie.'
  ),
  'O que te interessa?': ('What are you interested in?', '¿Qué te interesa?'),
  'Escolha 3 ou mais. Seu feed se ajusta ao que você lê.': (
    'Pick 3 or more. Your feed adapts to what you read.',
    'Elige 3 o más. Tu feed se adapta a lo que lees.'
  ),
  'Quantos alertas você quer?': (
    'How many alerts do you want?',
    '¿Cuántas alertas quieres?'
  ),
  'Você controla o barulho. Dá pra mudar a qualquer momento.': (
    'You control your notifications and can change them any time.',
    'Tú controlas las alertas y puedes cambiarlas cuando quieras.'
  ),
  'Silêncio das 23h às 7h': (
    'Quiet hours: 11 pm to 7 am',
    'Silencio de 23 h a 7 h'
  ),
  'Seja o primeiro a saber': (
    'Be the first to know',
    'Sé el primero en enterarte'
  ),
  'Ativar notificações': ('Enable notifications', 'Activar notificaciones'),
  'Resumo da manhã': ('Morning digest', 'Resumen de la mañana'),
  'À frente da imprensa BR, em média': (
    'Ahead of the Brazilian press, on average',
    'Por delante de la prensa brasileña, en promedio'
  ),
  'à frente da imprensa BR, em média': (
    'ahead of the Brazilian press, on average',
    'por delante de la prensa brasileña, en promedio'
  ),
  'furos antes de todo mundo': (
    'scoops before everyone else',
    'primicias antes que nadie'
  ),
  'Salvo pra ler depois': ('Saved for later', 'Guardado para más tarde'),
  'Removido dos salvos': (
    'Removed from saved articles',
    'Quitado de guardados'
  ),
  'Não foi possível abrir a página.': (
    'Could not open the page.',
    'No se pudo abrir la página.'
  ),
  'Saindo…': ('Signing out…', 'Cerrando sesión…'),
  'Lida': ('Read', 'Leído'),
  'Salve matérias pra ler depois': (
    'Save articles to read later',
    'Guarda artículos para leer después'
  ),
  'O que você terminar de ler fica aqui': (
    'Finished articles appear here',
    'Los artículos leídos aparecen aquí'
  ),
  'Tópicos atualizados': ('Topics updated', 'Temas actualizados'),
  'Salvar tópicos': ('Save topics', 'Guardar temas'),
  'Crie sua conta para escolher seus interesses e montar seu feed.': (
    'Create an account to select your interests and build your feed.',
    'Crea una cuenta para elegir tus intereses y crear tu feed.'
  ),
  'Entre para continuar e personalizar suas notícias.': (
    'Sign in to continue and personalize your news.',
    'Inicia sesión para continuar y personalizar tus noticias.'
  ),
  'Siga tópicos pra montar este feed': (
    'Follow topics to build this feed',
    'Sigue temas para crear este feed'
  ),
  'Escolha o que te interessa e a gente avisa primeiro.': (
    'Choose what interests you and we’ll keep you updated.',
    'Elige tus intereses y te mantendremos al tanto.'
  ),
  'Puxe pra atualizar. A IA segue vasculhando as fontes.': (
    'Pull to refresh while we check the sources.',
    'Desliza para actualizar mientras revisamos las fuentes.'
  ),
  'Rumores aparecem no feed com o aviso “não confirmado”.': (
    'Rumors appear in the feed with an “unconfirmed” label.',
    'Los rumores aparecen con la etiqueta «sin confirmar».'
  ),
  'A velocidade não pode custar credibilidade. Rumores ficam escondidos.': (
    'Rumors are hidden from the feed.',
    'Los rumores se ocultan del feed.'
  ),
  'Modelos, agentes, pesquisa e regulação.': (
    'Models, agents, research, and regulation.',
    'Modelos, agentes, investigación y regulación.'
  ),
  'Ataques, vazamentos, falhas e correções.': (
    'Attacks, leaks, vulnerabilities, and fixes.',
    'Ataques, filtraciones, fallos y correcciones.'
  ),
  'Linguagens, ferramentas e open source.': (
    'Languages, tools, and open source.',
    'Lenguajes, herramientas y código abierto.'
  ),
  'Chips e hardware': ('Chips and hardware', 'Chips y hardware'),
  'GPUs, fábricas, semicondutores e data centers.': (
    'GPUs, factories, semiconductors, and data centers.',
    'GPU, fábricas, semiconductores y centros de datos.'
  ),
  'Tech no Brasil': ('Tech in Brazil', 'Tecnología en Brasil'),
  'Foguetes, satélites e exploração espacial.': (
    'Rockets, satellites, and space exploration.',
    'Cohetes, satélites y exploración espacial.'
  ),
  'Rodadas, aquisições e quem está crescendo.': (
    'Funding, acquisitions, and growing companies.',
    'Financiación, adquisiciones y empresas en crecimiento.'
  ),
  'Celulares, wearables e lançamentos.': (
    'Phones, wearables, and launches.',
    'Móviles, wearables y lanzamientos.'
  ),
  'Consoles, estúdios e a indústria de jogos.': (
    'Consoles, studios, and the gaming industry.',
    'Consolas, estudios y la industria de videojuegos.'
  ),
  'Leis, governo e o que muda pra quem usa tecnologia.': (
    'Laws, government, and changes that affect tech users.',
    'Leyes, gobierno y cambios para quienes usan tecnología.'
  ),
  'Bitcoin, blockchain e ativos digitais.': (
    'Bitcoin, blockchain, and digital assets.',
    'Bitcoin, blockchain y activos digitales.'
  ),
  'Startups, governo e empresas brasileiras.': (
    'Brazilian startups, government, and companies.',
    'Startups, gobierno y empresas brasileñas.'
  ),
  'Editar perfil': ('Edit profile', 'Editar perfil'),
  'Assinar o Pro': ('Get Pro', 'Suscribirse a Pro'),
  'Cancelar assinatura do Pro': (
    'Cancel Pro subscription',
    'Cancelar suscripción a Pro',
  ),
  'Pro ativo até': ('Pro active until', 'Pro activo hasta'),
  'Cancelar o NewsHertz Pro?': (
    'Cancel NewsHertz Pro?',
    '¿Cancelar NewsHertz Pro?',
  ),
  'Não haverá novas cobranças.': (
    'You won’t be charged again.',
    'No habrá nuevos cobros.',
  ),
  'Não haverá novas cobranças. Seu Pro continua até {date} e depois a conta volta ao plano grátis.':
      (
    'You won’t be charged again. Your Pro stays active until {date}, then your account returns to the free plan.',
    'No habrá nuevos cobros. Tu Pro sigue activo hasta el {date} y después la cuenta vuelve al plan gratis.',
  ),
  'Cancelar assinatura': ('Cancel subscription', 'Cancelar suscripción'),
  'Cancelando…': ('Canceling…', 'Cancelando…'),
  'Manter assinatura': ('Keep subscription', 'Mantener suscripción'),
  'NewsHertz Pro liberado!': (
    'NewsHertz Pro unlocked!',
    '¡NewsHertz Pro activado!',
  ),
  'Assinatura do Pro cancelada.': (
    'Pro subscription canceled.',
    'Suscripción a Pro cancelada.',
  ),
  'Não foi possível cancelar agora. Tente novamente.': (
    'Couldn’t cancel right now. Try again.',
    'No se pudo cancelar ahora. Inténtalo de nuevo.',
  ),
  'A assinatura do Pro também é cancelada, e você perde o Pro na hora.': (
    'Your Pro subscription is also canceled, and you lose Pro right away.',
    'La suscripción a Pro también se cancela y pierdes Pro de inmediato.',
  ),
  'Adicionar foto': ('Add photo', 'Añadir foto'),
  'Trocar foto': ('Change photo', 'Cambiar foto'),
  'Remover foto': ('Remove photo', 'Eliminar foto'),
  'Sobre você': ('About you', 'Sobre ti'),
  'Perfil atualizado.': ('Profile updated.', 'Perfil actualizado.'),
  'Li esta notícia': ('I read this story', 'Leí esta noticia'),
  'Sua sessão expirou. Entre novamente.': (
    'Your session expired. Please sign in again.',
    'Tu sesión expiró. Vuelve a iniciar sesión.'
  ),
  'Confirmando…': ('Confirming…', 'Confirmando…'),
  'Leitura confirmada': ('Read confirmed', 'Lectura confirmada'),
  'Confirme quando terminar de ler: conta para sua sequência e seus furos.': (
    'Confirm when you finish reading: it counts toward your streak and scoops.',
    'Confirma al terminar de leer: cuenta para tu racha y tus primicias.'
  ),
  'Leitura confirmada · +1 furo · {n} dias seguidos': (
    'Read confirmed · +1 scoop · {n}-day streak',
    'Lectura confirmada · +1 primicia · {n} días seguidos'
  ),
  'Leitura confirmada · {n} dias seguidos': (
    'Read confirmed · {n}-day streak',
    'Lectura confirmada · {n} días seguidos'
  ),
  'Você já tinha confirmado esta leitura.': (
    'You had already confirmed this read.',
    'Ya habías confirmado esta lectura.'
  ),
  'Não foi possível confirmar a leitura.': (
    'Could not confirm the read.',
    'No se pudo confirmar la lectura.'
  ),
  'Informe um nome válido.': (
    'Enter a valid name.',
    'Introduce un nombre válido.'
  ),
  'Não foi possível abrir a galeria.': (
    'Could not open your photos.',
    'No se pudo abrir la galería.'
  ),
  'Não foi possível salvar o perfil.': (
    'Could not save the profile.',
    'No se pudo guardar el perfil.'
  ),
  'Escolha uma imagem JPG ou PNG de até 256 KB.': (
    'Choose a JPG or PNG image up to 256 KB.',
    'Elige una imagen JPG o PNG de hasta 256 KB.',
  ),
  // Editar perfil
  'Título': ('Headline', 'Titular'),
  'Ex.: Dev mobile, Jornalista': (
    'E.g. Mobile dev, Journalist',
    'Ej.: Dev móvil, Periodista'
  ),
  'Pronomes': ('Pronouns', 'Pronombres'),
  'ele/dele': ('he/him', 'él'),
  'Localização': ('Location', 'Ubicación'),
  'Cidade, estado': ('City, state', 'Ciudad, región'),
  'Site ou link': ('Website or link', 'Sitio o enlace'),
  'Informe um site válido.': (
    'Enter a valid website.',
    'Introduce un sitio válido.'
  ),
  'Cor de destaque': ('Accent color', 'Color de acento'),
  'COR DE DESTAQUE': ('ACCENT COLOR', 'COLOR DE ACENTO'),
  'PERFIL': ('PROFILE', 'PERFIL'),
  'DETALHES': ('DETAILS', 'DETALLES'),
  'Verde': ('Green', 'Verde'),
  'Azul': ('Blue', 'Azul'),
  'Roxo': ('Purple', 'Morado'),
  'Laranja': ('Orange', 'Naranja'),
  'Vermelho': ('Red', 'Rojo'),
  'Ciano': ('Cyan', 'Cian'),
  'Rosa': ('Pink', 'Rosa'),
  'Seu nome': ('Your name', 'Tu nombre'),
  'Como você quer aparecer': (
    'How you want to appear',
    'Cómo quieres aparecer'
  ),
  'Conte em poucas palavras o que você faz ou acompanha.': (
    'In a few words, what you do or follow.',
    'En pocas palabras, qué haces o sigues.'
  ),
  'JPG ou PNG de até 256 KB.': (
    'JPG or PNG up to 256 KB.',
    'JPG o PNG de hasta 256 KB.'
  ),
  'Foto do perfil': ('Profile photo', 'Foto de perfil'),
  'A mudança vale quando você salvar.': (
    'The change applies when you save.',
    'El cambio se aplica al guardar.'
  ),
  'Escolher outra foto': ('Choose another photo', 'Elegir otra foto'),
  'Salvando…': ('Saving…', 'Guardando…'),
  // App Store: conta, privacidade, IA e moderação
  'Permitir': (
    'Allow',
    'Permitir',
  ),
  'Desbloquear': (
    'Unblock',
    'Desbloquear',
  ),
  'Termos de Uso': (
    'Terms of Use',
    'Términos de uso',
  ),
  'Política de Privacidade': (
    'Privacy Policy',
    'Política de privacidad',
  ),
  'Ajuda e contato': (
    'Help and contact',
    'Ayuda y contacto',
  ),
  'PRIVACIDADE E SUPORTE': (
    'PRIVACY AND SUPPORT',
    'PRIVACIDAD Y SOPORTE',
  ),
  'Recursos de IA': (
    'AI features',
    'Funciones de IA',
  ),
  'Usuários bloqueados': (
    'Blocked users',
    'Usuarios bloqueados',
  ),
  'Você não bloqueou ninguém.': (
    'You haven’t blocked anyone.',
    'No has bloqueado a nadie.',
  ),
  'Bate-papo com o Bip, roteiros de vídeo, narração em áudio e tradução usam o Google Gemini. Só o texto público das matérias e o que você escreve para o Bip são enviados, nunca seus dados.':
      (
    'Chatting with Bip, video scripts, audio narration and translation use Google Gemini. Only the public article text and what you write to Bip are sent, never your data.',
    'El chat con Bip, los guiones de video, la narración en audio y la traducción usan Google Gemini. Solo se envía el texto público de las noticias y lo que le escribes a Bip, nunca tus datos.',
  ),
  'Excluir conta': (
    'Delete account',
    'Eliminar cuenta',
  ),
  'Excluindo…': (
    'Deleting…',
    'Eliminando…',
  ),
  'Excluir sua conta?': (
    'Delete your account?',
    '¿Eliminar tu cuenta?',
  ),
  'Isso apaga para sempre seu perfil, tópicos, matérias salvas, histórico de leitura, alertas, comentários e publicações. Não dá para desfazer.':
      (
    'This permanently deletes your profile, topics, saved articles, reading history, alerts, comments and posts. It can’t be undone.',
    'Esto borra para siempre tu perfil, temas, noticias guardadas, historial de lectura, alertas, comentarios y publicaciones. No se puede deshacer.',
  ),
  'Excluir conta permanentemente': (
    'Delete account permanently',
    'Eliminar cuenta definitivamente',
  ),
  'Usar recursos de IA?': (
    'Use AI features?',
    '¿Usar funciones de IA?',
  ),
  'O bate-papo com o Bip, os roteiros de vídeo, a narração em áudio e a tradução das matérias são feitos pelo Google Gemini, um serviço de inteligência artificial.':
      (
    'Chatting with Bip, video scripts, audio narration and article translation are done by Google Gemini, an artificial intelligence service.',
    'El chat con Bip, los guiones de video, la narración en audio y la traducción de las noticias los hace Google Gemini, un servicio de inteligencia artificial.',
  ),
  'Enviamos só o texto público das matérias e o que você escreve para o Bip. Seu nome, email e histórico nunca são enviados.':
      (
    'We only send the public article text and what you write to Bip. Your name, email and history are never sent.',
    'Solo enviamos el texto público de las noticias y lo que le escribes a Bip. Tu nombre, email e historial nunca se envían.',
  ),
  'Você pode desligar quando quiser em Perfil > Recursos de IA.': (
    'You can turn this off anytime in Profile > AI features.',
    'Puedes desactivarlo cuando quieras en Perfil > Funciones de IA.',
  ),
  'Ver Política de Privacidade': (
    'View Privacy Policy',
    'Ver política de privacidad',
  ),
  'Ao continuar, você concorda com os': (
    'By continuing, you agree to the',
    'Al continuar, aceptas los',
  ),
  'e a': (
    'and the',
    'y la',
  ),
  'Denunciar ou bloquear': (
    'Report or block',
    'Denunciar o bloquear',
  ),
  'Denunciar comentário': (
    'Report comment',
    'Denunciar comentario',
  ),
  'Bloquear {name}': (
    'Block {name}',
    'Bloquear a {name}',
  ),
  'Ao bloquear, você deixa de ver os comentários dessa pessoa. Dá para desbloquear em Perfil > Usuários bloqueados.':
      (
    'When you block someone, you stop seeing their comments. You can unblock in Profile > Blocked users.',
    'Al bloquear, dejas de ver los comentarios de esa persona. Puedes desbloquear en Perfil > Usuarios bloqueados.',
  ),
  'Por que você está denunciando?': (
    'Why are you reporting this?',
    '¿Por qué lo denuncias?',
  ),
  'Spam ou propaganda': (
    'Spam or advertising',
    'Spam o publicidad',
  ),
  'Conteúdo ofensivo ou discurso de ódio': (
    'Offensive content or hate speech',
    'Contenido ofensivo o discurso de odio',
  ),
  'Assédio ou ameaça': (
    'Harassment or threat',
    'Acoso o amenaza',
  ),
  'Outro motivo': (
    'Other reason',
    'Otro motivo',
  ),
  'Você não verá mais comentários de {name}.': (
    'You won’t see comments from {name} anymore.',
    'Ya no verás comentarios de {name}.',
  ),
  'Obrigado. O comentário foi ocultado e será analisado pela nossa equipe em até 24 horas.':
      (
    'Thanks. The comment was hidden and will be reviewed by our team within 24 hours.',
    'Gracias. El comentario se ocultó y nuestro equipo lo revisará en menos de 24 horas.',
  ),
  'Bom te ver de novo. Suas notícias continuam de onde você parou.': (
    'Good to see you again. Your news picks up where you left off.',
    'Qué bueno verte de nuevo. Tus noticias siguen donde las dejaste.',
  ),
  'Informe o email da sua conta. Enviamos um link para você criar uma nova senha.':
      (
    'Enter your account email. We\'ll send you a link to create a new password.',
    'Ingresa el correo de tu cuenta. Te enviamos un enlace para crear una nueva contraseña.',
  ),
  'Escolha uma nova senha com pelo menos 8 caracteres.': (
    'Choose a new password with at least 8 characters.',
    'Elige una nueva contraseña de al menos 8 caracteres.',
  ),
  'ou com seu email': (
    'or with your email',
    'o con tu correo',
  ),
  'Como quer ser chamado': (
    'What should we call you',
    'Cómo quieres que te llamemos',
  ),
  'Pelo menos 8 caracteres': (
    'At least 8 characters',
    'Al menos 8 caracteres',
  ),
  'Sua senha': (
    'Your password',
    'Tu contraseña',
  ),
  'Repita a senha': (
    'Repeat the password',
    'Repite la contraseña',
  ),
  'As senhas precisam ser iguais.': (
    'Passwords must match.',
    'Las contraseñas deben coincidir.',
  ),
  'Ainda não tem conta?': (
    'Don\'t have an account?',
    '¿Aún no tienes cuenta?',
  ),
  'Já tem conta?': (
    'Already have an account?',
    '¿Ya tienes cuenta?',
  ),
  'Traduzido': (
    'Translated',
    'Traducido',
  ),
  'Extraído da página do veículo para leitura no app.': (
    'Taken from the publisher\'s page for reading in the app.',
    'Extraído de la página del medio para leer en la app.',
  ),
  'Bip, o ajudante do NewsHertz': (
    'Bip, the NewsHertz helper',
    'Bip, el ayudante de NewsHertz',
  ),
  'Eu sou o Bip, seu ajudante aqui no NewsHertz.': (
    'I\'m Bip, your helper here at NewsHertz.',
    'Soy Bip, tu ayudante aquí en NewsHertz.',
  ),
  'Como posso te ajudar?': (
    'How can I help?',
    '¿Cómo te ayudo?',
  ),
  'Sugestões': (
    'Suggestions',
    'Sugerencias',
  ),
  'Procurando nas notícias…': (
    'Searching the news…',
    'Buscando en las noticias…',
  ),
  'Copiar': (
    'Copy',
    'Copiar',
  ),
  'Copiado': (
    'Copied',
    'Copiado',
  ),
  'Copiar resposta': (
    'Copy answer',
    'Copiar respuesta',
  ),
  'Resume a primeira pra mim': (
    'Summarize the first one',
    'Resúmeme la primera',
  ),
  'Qual é a mais importante?': (
    'Which one matters most?',
    '¿Cuál es la más importante?',
  ),
  'Continue lendo': (
    'Keep reading',
    'Sigue leyendo',
  ),
  'Sequência': (
    'Streak',
    'Racha',
  ),
  'Você soube antes da imprensa BR': (
    'You knew before the Brazilian press',
    'Lo supiste antes que la prensa brasileña',
  ),
  'Pergunte ao Bip': (
    'Ask Bip',
    'Pregúntale a Bip',
  ),
  'O que tá rolando agora?': (
    'What\'s happening now?',
    '¿Qué está pasando ahora?',
  ),
  'Tem algo urgente?': (
    'Anything urgent?',
    '¿Hay algo urgente?',
  ),
  'O que eu salvei?': (
    'What did I save?',
    '¿Qué guardé?',
  ),
  'Me surpreenda': (
    'Surprise me',
    'Sorpréndeme',
  ),
  'Como uso o app?': (
    'How do I use the app?',
    '¿Cómo uso la app?',
  ),
  'Não consegui buscar as notícias agora. Confere a internet e me pergunta de novo?':
      (
    'I couldn\'t fetch the news right now. Check your connection and ask me again?',
    'No pude buscar las noticias ahora. ¿Revisas la conexión y me preguntas de nuevo?',
  ),
  'Ainda não chegou nada novo nos seus tópicos. Daqui a pouco eu olho de novo.':
      (
    'Nothing new in your topics yet. I\'ll check again soon.',
    'Todavía no llegó nada nuevo en tus temas. En un rato vuelvo a mirar.',
  ),
  'Separei as {n} mais quentes dos seus tópicos:': (
    'Here are the {n} hottest from your topics:',
    'Separé las {n} más calientes de tus temas:',
  ),
  'Tudo tranquilo: nenhuma notícia urgente nos seus tópicos agora.': (
    'All calm: no urgent news in your topics right now.',
    'Todo tranquilo: ninguna noticia urgente en tus temas ahora.',
  ),
  'Atenção! Tem 1 notícia urgente:': (
    'Heads up! There\'s 1 urgent story:',
    '¡Atención! Hay 1 noticia urgente:',
  ),
  'Atenção! Tem {n} notícias urgentes:': (
    'Heads up! There are {n} urgent stories:',
    '¡Atención! Hay {n} noticias urgentes:',
  ),
  'Você não tem nada guardado pra ler depois. Toque no marcador de uma matéria e eu seguro ela pra você.':
      (
    'You have nothing saved for later. Tap the bookmark on a story and I\'ll keep it for you.',
    'No tienes nada guardado para después. Toca el marcador de una noticia y te la guardo.',
  ),
  'Tem 1 matéria te esperando, uns {min} min de leitura:': (
    '1 story is waiting for you, about {min} min of reading:',
    'Te espera 1 noticia, unos {min} min de lectura:',
  ),
  'Tem {n} matérias te esperando, uns {min} min de leitura:': (
    '{n} stories are waiting for you, about {min} min of reading:',
    'Te esperan {n} noticias, unos {min} min de lectura:',
  ),
  'Procurei, mas não achei nada diferente agora. Tenta de novo daqui a pouco?':
      (
    'I looked, but found nothing different right now. Try again in a bit?',
    'Busqué, pero no encontré nada distinto ahora. ¿Pruebas en un rato?',
  ),
  'Que tal sair um pouco da bolha? Olha essa de {topic}:': (
    'How about leaving your bubble a bit? Check this one from {topic}:',
    '¿Qué tal salir un poco de la burbuja? Mira esta de {topic}:',
  ),
  'Olha essa de {topic} que eu achei:': (
    'Check this one from {topic} I found:',
    'Mira esta de {topic} que encontré:',
  ),
  'Umas dicas rápidas:': (
    'A few quick tips:',
    'Unos consejos rápidos:',
  ),
  'Toque no marcador de uma matéria pra salvar. Ela fica disponível até sem internet.':
      (
    'Tap a story\'s bookmark to save it. It stays available even offline.',
    'Toca el marcador de una noticia para guardarla. Queda disponible incluso sin internet.',
  ),
  'Em Salvos, arraste uma matéria pro lado pra marcar como lida.': (
    'In Saved, swipe a story sideways to mark it as read.',
    'En Guardados, desliza una noticia hacia el lado para marcarla como leída.',
  ),
  'Dentro da matéria, toque em ouvir e eu leio pra você.': (
    'Inside a story, tap listen and I\'ll read it to you.',
    'Dentro de la noticia, toca escuchar y te la leo.',
  ),
  'Em Perfil, escolha os tópicos que você segue e quais alertas quer receber.':
      (
    'In Profile, pick the topics you follow and which alerts you want.',
    'En Perfil, elige los temas que sigues y qué alertas quieres recibir.',
  ),
  'O selo "Primeiro no Brasil" mostra quando a gente deu a notícia antes de todo mundo.':
      (
    'The "First in Brazil" badge shows when we broke the story before everyone else.',
    'El sello "Primero en Brasil" muestra cuando dimos la noticia antes que nadie.',
  ),
  '1 notícia urgente nos seus tópicos.': (
    '1 urgent story in your topics.',
    '1 noticia urgente en tus temas.',
  ),
  '{n} notícias urgentes nos seus tópicos.': (
    '{n} urgent stories in your topics.',
    '{n} noticias urgentes en tus temas.',
  ),
  'Você está há {n} dias seguidos lendo. Bora manter?': (
    'You\'ve been reading {n} days in a row. Keep it going?',
    'Llevas {n} días seguidos leyendo. ¿Seguimos?',
  ),
  'Dúvida sobre a matéria? Me pergunta!': (
    'Questions about this story? Ask me!',
    '¿Dudas sobre la noticia? ¡Pregúntame!'
  ),
  'Conversar com o Bip sobre esta matéria': (
    'Chat with Bip about this story',
    'Hablar con Bip sobre esta noticia'
  ),
  'Pergunte qualquer coisa sobre esta matéria.': (
    'Ask anything about this story.',
    'Pregunta lo que quieras sobre esta noticia.'
  ),
  'Pergunte sobre a matéria…': (
    'Ask about the story…',
    'Pregunta sobre la noticia…'
  ),
  'Resume pra mim': ('Sum it up for me', 'Resúmemela'),
  'Por que isso importa?': ('Why does it matter?', '¿Por qué importa?'),
  'Explica de um jeito simples': (
    'Explain it simply',
    'Explícalo de forma sencilla'
  ),
  'Sobre a matéria "{title}": {question}': (
    'About the story "{title}": {question}',
    'Sobre la noticia "{title}": {question}'
  ),
  'Converse com o Bip…': (
    'Chat with Bip…',
    'Habla con Bip…',
  ),
  'Enviar para o Bip': (
    'Send to Bip',
    'Enviar a Bip',
  ),
  'Bip está digitando…': (
    'Bip is typing…',
    'Bip está escribiendo…',
  ),
  'Tô sem internet agora. Quando a conexão voltar, me chama de novo!': (
    'I\'m offline right now. Call me again when the connection is back!',
    'Estoy sin internet ahora. ¡Cuando vuelva la conexión, llámame de nuevo!',
  ),
  'Baixando a versão {version}…': (
    'Downloading version {version}…',
    'Descargando la versión {version}…',
  ),
  'Abrindo a versão {version}…': (
    'Opening version {version}…',
    'Abriendo la versión {version}…',
  ),
  'Só um instante.': (
    'Just a moment.',
    'Un momento.',
  ),
  'Versão {version} disponível': (
    'Version {version} available',
    'Versión {version} disponible',
  ),
  'Não deu para ativar as notificações agora. Tenta de novo mais tarde.': (
    'Couldn\'t turn on notifications right now. Try again later.',
    'No se pudieron activar las notificaciones ahora. Inténtalo más tarde.',
  ),
  'Permita as notificações do NewsHertz nos ajustes do aparelho.': (
    'Allow NewsHertz notifications in your device settings.',
    'Permite las notificaciones de NewsHertz en los ajustes del dispositivo.',
  ),
  'No iPhone, adicione o NewsHertz à Tela de Início para receber notificações.':
      (
    'On iPhone, add NewsHertz to your Home Screen to get notifications.',
    'En iPhone, añade NewsHertz a la pantalla de inicio para recibir notificaciones.',
  ),
  'Tem novidade no NewsHertz. Atualiza aí!': (
    'There\'s something new in NewsHertz. Update now!',
    'Hay novedades en NewsHertz. ¡Actualiza!',
  ),
  'Atualizar': (
    'Update',
    'Actualizar',
  ),
  'Libere "Instalar apps desconhecidos" para o NewsHertz e toque em Atualizar de novo.':
      (
    'Allow "Install unknown apps" for NewsHertz and tap Update again.',
    'Permite "Instalar apps desconocidas" para NewsHertz y toca Actualizar de nuevo.',
  ),
  'Não deu para baixar a atualização. Tenta de novo?': (
    'Couldn\'t download the update. Try again?',
    'No se pudo descargar la actualización. ¿Intentas de nuevo?',
  ),
  'Ao bloquear, vocês deixam de ver as publicações e os comentários um do outro. Dá para desbloquear em Perfil > Usuários bloqueados.':
      (
    'Blocking hides your posts and comments from each other. You can unblock in Profile > Blocked users.',
    'Al bloquear, dejan de ver las publicaciones y los comentarios del otro. Puedes desbloquear en Perfil > Usuarios bloqueados.',
  ),
  'Você não verá mais publicações de {name}.': (
    'You won’t see posts from {name} anymore.',
    'Ya no verás publicaciones de {name}.',
  ),
  'Excluir publicação?': (
    'Delete this post?',
    '¿Eliminar esta publicación?',
  ),
  'Excluir publicação': (
    'Delete post',
    'Eliminar publicación',
  ),
  'Denunciar publicação': (
    'Report post',
    'Denunciar publicación',
  ),
  'Obrigado. A publicação foi ocultada para você e será analisada pela nossa equipe em até 24 horas.':
      (
    'Thank you. The post was hidden for you and our team will review it within 24 hours.',
    'Gracias. La publicación se ocultó para ti y nuestro equipo la revisará en un plazo de 24 horas.',
  ),
  'Ver o perfil de {name}': (
    'View {name}’s profile',
    'Ver el perfil de {name}',
  ),
  'Nova publicação': (
    'New post',
    'Nueva publicación',
  ),
  'O que está acontecendo na tecnologia?': (
    'What’s happening in tech?',
    '¿Qué está pasando en la tecnología?',
  ),
  'Publicar': (
    'Post',
    'Publicar',
  ),
  'Meu perfil': (
    'My profile',
    'Mi perfil',
  ),
  'Seja a primeira pessoa a publicar': (
    'Be the first to post',
    'Sé la primera persona en publicar',
  ),
  'Conte uma novidade, dê sua opinião ou faça uma pergunta.': (
    'Share some news, give your opinion or ask a question.',
    'Cuenta una novedad, da tu opinión o haz una pregunta.',
  ),
  'Siga pessoas para ver as publicações delas aqui.': (
    'Follow people to see their posts here.',
    'Sigue a personas para ver sus publicaciones aquí.',
  ),
  'Publicação': (
    'Post',
    'Publicación',
  ),
  'Publicação indisponível': (
    'Post unavailable',
    'Publicación no disponible',
  ),
  'Ainda não há respostas. Que tal começar?': (
    'No replies yet. Want to start?',
    'Aún no hay respuestas. ¿Empiezas tú?',
  ),
  'Este perfil não está disponível.': (
    'This profile isn’t available.',
    'Este perfil no está disponible.',
  ),
  'Nenhuma publicação ainda': (
    'No posts yet',
    'Aún no hay publicaciones',
  ),
  'Seguir': (
    'Follow',
    'Seguir',
  ),
  'publicação': (
    'post',
    'publicación',
  ),
  'publicações': (
    'posts',
    'publicaciones',
  ),
  'seguidor': (
    'follower',
    'seguidor',
  ),
  'seguidores': (
    'followers',
    'seguidores',
  ),
  'seguindo': (
    'following',
    'siguiendo',
  ),
  'Histórico': (
    'History',
    'Historial',
  ),
  'Nova conversa': (
    'New chat',
    'Nueva conversación',
  ),
  'Apagar tudo': (
    'Delete all',
    'Borrar todo',
  ),
  'Apagar todas as conversas?': (
    'Delete all chats?',
    '¿Borrar todas las conversaciones?',
  ),
  'Isso não dá para desfazer.': (
    'This can’t be undone.',
    'Esto no se puede deshacer.',
  ),
  'Nenhuma conversa ainda': (
    'No chats yet',
    'Aún no hay conversaciones',
  ),
  'O que você conversar com o Bip fica guardado aqui, só neste aparelho.': (
    'Your chats with Bip are kept here, on this device only.',
    'Lo que hables con Bip se guarda aquí, solo en este dispositivo.',
  ),
  'Apagar esta conversa?': (
    'Delete this chat?',
    '¿Borrar esta conversación?',
  ),
  'Não consegui responder agora. Tenta de novo?': (
    'I couldn’t answer right now. Try again?',
    'No pude responder ahora. ¿Lo intentas de nuevo?',
  ),
  '{n} dias seguidos!': (
    '{n} days in a row!',
    '¡{n} días seguidos!',
  ),
  'Sua sequência tá pegando fogo!': (
    'Your streak is on fire!',
    '¡Tu racha está en llamas!',
  ),
  'Publique o que você pensa das novidades': (
    'Post what you think about the news',
    'Publica lo que piensas de las novedades',
  ),
  'Responda e curta outras publicações': (
    'Reply to and like other posts',
    'Responde y dale me gusta a otras publicaciones',
  ),
  'Siga pessoas e monte o seu feed': (
    'Follow people and build your feed',
    'Sigue a personas y arma tu feed',
  ),
  'Abriu': (
    'Now open',
    'Ya abrió',
  ),
  'Debata os furos com quem vive de tecnologia.': (
    'Discuss the scoops with people who live and breathe tech.',
    'Debate las primicias con quienes viven de la tecnología.',
  ),
  'Entrar na Comunidade': (
    'Join the Community',
    'Entrar en la Comunidad',
  ),
  'Publique, comente e siga quem vive de tecnologia.': (
    'Post, comment and follow people who live and breathe tech.',
    'Publica, comenta y sigue a quienes viven de la tecnología.',
  ),
  'O login com o Google não foi concluído. Toque de novo para entrar pelo navegador.':
      (
    'Google sign-in wasn’t completed. Tap again to sign in with the browser.',
    'El acceso con Google no se completó. Toca de nuevo para entrar con el navegador.',
  ),
  'Continuar com email': (
    'Continue with email',
    'Continuar con correo',
  ),
  'Crie sua conta e o Bip separa o que importa pra você.': (
    'Create your account and Bip picks what matters to you.',
    'Crea tu cuenta y Bip separa lo que te importa.',
  ),
  'Que bom te ver de novo': (
    'Good to see you again',
    'Qué bueno verte de nuevo',
  ),
  'Entre para continuar de onde parou.': (
    'Sign in to pick up where you left off.',
    'Inicia sesión para seguir donde lo dejaste.',
  ),
  'Qual é o seu email?': (
    'What’s your email?',
    '¿Cuál es tu correo?',
  ),
  'É com ele que você entra no app.': (
    'You’ll use it to sign in.',
    'Con él entras en la app.',
  ),
  'Crie uma senha': (
    'Create a password',
    'Crea una contraseña',
  ),
  'Crie uma nova senha': (
    'Create a new password',
    'Crea una nueva contraseña',
  ),
  'Pode digitar, eu não olho.': (
    'Go ahead and type, I’m not looking.',
    'Escribe tranquilo, no miro.',
  ),
  'Como posso te chamar?': (
    'What should I call you?',
    '¿Cómo te llamo?',
  ),
  'Seu nome aparece no perfil e na comunidade.': (
    'Your name shows on your profile and in the community.',
    'Tu nombre aparece en el perfil y en la comunidad.',
  ),
  'Vamos criar outra senha': (
    'Let’s create another password',
    'Vamos a crear otra contraseña',
  ),
  'Informe seu email e eu te mando um link.': (
    'Enter your email and I’ll send you a link.',
    'Ingresa tu correo y te envío un enlace.',
  ),
  'Confira seu email': (
    'Check your email',
    'Revisa tu correo',
  ),
  'Se houver uma conta com esse endereço, o link chega em alguns minutos. Olhe também o spam.':
      (
    'If there’s an account with that address, the link will arrive in a few minutes. Check your spam too.',
    'Si hay una cuenta con esa dirección, el enlace llegará en unos minutos. Revisa también el spam.',
  ),
  'Voltar para o login': (
    'Back to sign in',
    'Volver al inicio de sesión',
  ),
  'Passo {n} de 3': (
    'Step {n} of 3',
    'Paso {n} de 3',
  ),
  'Mostrar': (
    'Show',
    'Mostrar',
  ),
  'Ocultar': (
    'Hide',
    'Ocultar',
  ),
  'Tudo certo com a senha.': (
    'Your password is good to go.',
    'Tu contraseña está lista.',
  ),
  'Falta 1 caractere.': (
    '1 more character.',
    'Falta 1 carácter.',
  ),
  'Faltam {n} caracteres.': (
    '{n} more characters.',
    'Faltan {n} caracteres.',
  ),
  'Pronto!': (
    'All set!',
    '¡Listo!',
  ),
  'Pronto, {name}!': (
    'All set, {name}!',
    '¡Listo, {name}!',
  ),
  'Sua conta está pronta. Agora escolha os assuntos que você quer acompanhar.':
      (
    'Your account is ready. Now choose the topics you want to follow.',
    'Tu cuenta está lista. Ahora elige los temas que quieres seguir.',
  ),
  'Escolher meus tópicos': (
    'Choose my topics',
    'Elegir mis temas',
  ),
  'Enviar link': ('Send link', 'Enviar enlace'),
  'Salvar nova senha': ('Save new password', 'Guardar nueva contraseña'),
  'Aguarde…': ('Please wait…', 'Espera…'),
  'Email ou senha não conferem. Tente de novo ou crie uma nova senha.': (
    'Email or password doesn’t match. Try again or create a new password.',
    'El correo o la contraseña no coinciden. Inténtalo de nuevo o crea una nueva contraseña.',
  ),
  'Roteiros de vídeo': (
    'Video scripts',
    'Guiones de video',
  ),
  'O Bip transforma notícias em vídeos seus.': (
    'Bip turns the news into videos of your own.',
    'Bip convierte las noticias en videos tuyos.',
  ),
  'Escolha as notícias e o Bip escreve um roteiro pronto para gravar.': (
    'Pick the news and Bip writes a script ready to record.',
    'Elige las noticias y Bip escribe un guion listo para grabar.',
  ),
  'Novo roteiro': (
    'New script',
    'Nuevo guion',
  ),
  'Meus roteiros': (
    'My scripts',
    'Mis guiones',
  ),
  'Formato': (
    'Format',
    'Formato',
  ),
  'Vídeo curto': (
    'Short video',
    'Video corto',
  ),
  'Vídeo longo': (
    'Long video',
    'Video largo',
  ),
  'Para Reels, TikTok e Shorts, com até 1 minuto.': (
    'For Reels, TikTok and Shorts, up to 1 minute.',
    'Para Reels, TikTok y Shorts, de hasta 1 minuto.',
  ),
  'Para o YouTube, com 3 a 5 minutos.': (
    'For YouTube, 3 to 5 minutes.',
    'Para YouTube, de 3 a 5 minutos.',
  ),
  'Tom': (
    'Tone',
    'Tono',
  ),
  'Descontraído': (
    'Casual',
    'Relajado',
  ),
  'Informativo': (
    'Informative',
    'Informativo',
  ),
  'Analítico': (
    'Analytical',
    'Analítico',
  ),
  'Recentes': (
    'Recent',
    'Recientes',
  ),
  'Buscar matérias': (
    'Search stories',
    'Buscar noticias',
  ),
  'Limpar busca': (
    'Clear search',
    'Borrar búsqueda',
  ),
  'Nenhuma matéria salva': (
    'No saved stories',
    'Ninguna noticia guardada',
  ),
  'Nenhuma matéria encontrada': (
    'No stories found',
    'No se encontraron noticias',
  ),
  'Escolha no máximo {n} matérias.': (
    'Choose up to {n} stories.',
    'Elige como máximo {n} noticias.',
  ),
  'Escolha de 1 a {n} matérias.': (
    'Choose 1 to {n} stories.',
    'Elige de 1 a {n} noticias.',
  ),
  '{n} de {max} matérias. Conta como uma conversa com o Bip.': (
    '{n} of {max} stories. Counts as one chat with Bip.',
    '{n} de {max} noticias. Cuenta como una conversación con Bip.',
  ),
  'Escrever roteiro': (
    'Write script',
    'Escribir guion',
  ),
  'O Bip está escrevendo seu roteiro': (
    'Bip is writing your script',
    'Bip está escribiendo tu guion',
  ),
  'Pode levar até um minuto. Se você sair desta tela, ele fica guardado em Meus roteiros.': (
    'It can take up to a minute. If you leave this screen, it will be saved in My scripts.',
    'Puede tardar hasta un minuto. Si sales de esta pantalla, quedará guardado en Mis guiones.',
  ),
  'Seu roteiro está pronto em Perfil > Roteiros.': (
    'Your script is ready in Profile > Video scripts.',
    'Tu guion está listo en Perfil > Guiones.',
  ),
  'Não consegui falar com o Bip. Confira a conexão e tente de novo.': (
    'Couldn’t reach Bip. Check your connection and try again.',
    'No pude hablar con Bip. Revisa la conexión e inténtalo de nuevo.',
  ),
  'Nenhum roteiro ainda': (
    'No scripts yet',
    'Aún no hay guiones',
  ),
  'Os roteiros que o Bip escrever ficam guardados neste aparelho.': (
    'Scripts Bip writes are saved on this device.',
    'Los guiones que escriba Bip se guardan en este dispositivo.',
  ),
  'Roteiros fazem parte do NewsHertz Pro': (
    'Scripts are part of NewsHertz Pro',
    'Los guiones son parte de NewsHertz Pro',
  ),
  'O Bip escreve a fala, sugere as imagens e prepara a legenda do seu vídeo.': (
    'Bip writes the narration, suggests the visuals and prepares your video’s caption.',
    'Bip escribe la narración, sugiere las imágenes y prepara el texto de tu video.',
  ),
  'Gancho': (
    'Hook',
    'Gancho',
  ),
  'Imagens': (
    'Visuals',
    'Imágenes',
  ),
  'Chamada final': (
    'Call to action',
    'Cierre',
  ),
  'Legenda do post': (
    'Post caption',
    'Texto de la publicación',
  ),
  'Baseado em': (
    'Based on',
    'Basado en',
  ),
  'Escrito por inteligência artificial. Confira os fatos nas matérias antes de publicar.': (
    'Written by artificial intelligence. Check the facts in the stories before posting.',
    'Escrito por inteligencia artificial. Verifica los datos en las noticias antes de publicar.',
  ),
  'Copiar roteiro': (
    'Copy script',
    'Copiar guion',
  ),
  'Excluir roteiro': (
    'Delete script',
    'Eliminar guion',
  ),
  'Roteiro copiado.': (
    'Script copied.',
    'Guion copiado.',
  ),
  'Legenda copiada.': (
    'Caption copied.',
    'Texto copiado.',
  ),
  'Roteiro excluído.': (
    'Script deleted.',
    'Guion eliminado.',
  ),
  'Roteiros de vídeo com o Bip fazem parte do NewsHertz Pro.': (
    'Video scripts with Bip are part of NewsHertz Pro.',
    'Los guiones de video con Bip son parte de NewsHertz Pro.',
  ),
  'Adicionar fotos': (
    'Add photos',
    'Añadir fotos',
  ),
  '{n} de {max} fotos': (
    '{n} of {max} photos',
    '{n} de {max} fotos',
  ),
  'Escolha fotos JPG ou PNG de até 4 MB.': (
    'Choose JPG or PNG photos up to 4 MB.',
    'Elige fotos JPG o PNG de hasta 4 MB.',
  ),
  'Cada publicação aceita até 4 fotos.': (
    'Each post can have up to 4 photos.',
    'Cada publicación admite hasta 4 fotos.',
  ),
  'Enviando fotos…': (
    'Uploading photos…',
    'Enviando fotos…',
  ),
  'Remover foto {n}': (
    'Remove photo {n}',
    'Quitar foto {n}',
  ),
  'Foto {n} de {total}': (
    'Photo {n} of {total}',
    'Foto {n} de {total}',
  ),
  'Não consegui ler uma das fotos. Escolha imagens JPG ou PNG.': (
    'One of the photos couldn’t be read. Choose JPG or PNG images.',
    'No pude leer una de las fotos. Elige imágenes JPG o PNG.',
  ),
  'Você já publicou muitas fotos hoje. Tente de novo amanhã.': (
    'You’ve posted a lot of photos today. Try again tomorrow.',
    'Ya publicaste muchas fotos hoy. Inténtalo de nuevo mañana.',
  ),
  'Nvidia, Apple, Google, Meta e outras gigantes, além dos bancos.': (
    'Nvidia, Apple, Google, Meta and other giants, plus the banks.',
    'Nvidia, Apple, Google, Meta y otras gigantes, además de los bancos.',
  ),
  'Pesquisar pessoas': (
    'Search people',
    'Buscar personas',
  ),
  'Nome ou @': (
    'Name or @',
    'Nombre o @',
  ),
  'Encontre pessoas': (
    'Find people',
    'Encuentra personas',
  ),
  'Digite o nome ou o @ de quem você procura.': (
    'Type the name or @ of who you’re looking for.',
    'Escribe el nombre o el @ de quien buscas.',
  ),
  'Ninguém encontrado': (
    'No one found',
    'No se encontró a nadie',
  ),
  'Confira o nome ou o @ e tente de novo.': (
    'Check the name or @ and try again.',
    'Revisa el nombre o el @ e inténtalo de nuevo.',
  ),
  'Você': (
    'You',
    'Tú',
  ),
  'Nome de usuário': (
    'Username',
    'Nombre de usuario',
  ),
  'seu_nome': (
    'your_name',
    'tu_nombre',
  ),
  'Use de 3 a 20 letras sem acento, números ou _, com pelo menos uma letra.': (
    'Use 3 to 20 unaccented letters, numbers or _, with at least one letter.',
    'Usa de 3 a 20 letras sin acento, números o _, con al menos una letra.',
  ),
  'Esse nome de usuário já está em uso. Escolha outro.': (
    'That username is already taken. Choose another.',
    'Ese nombre de usuario ya está en uso. Elige otro.',
  ),
  'Esse nome de usuário não pode ser usado. Escolha outro.': (
    'That username can’t be used. Choose another.',
    'Ese nombre de usuario no se puede usar. Elige otro.',
  ),
  'Avisos da Comunidade': (
    'Community alerts',
    'Avisos de la Comunidad',
  ),
  'Furos dos seus tópicos e novidades da Comunidade aparecem aqui.': (
    'Scoops from your topics and Community updates show up here.',
    'Las primicias de tus temas y las novedades de la Comunidad aparecen aquí.',
  ),
  'Mais conversas com o Bip, briefing completo em áudio, selo de verificado, perfil completo e roteiros de vídeo sobre as notícias.': (
    'More chats with Bip, the full audio briefing, a verified badge, a complete profile and video scripts about the news.',
    'Más conversaciones con Bip, el briefing completo en audio, insignia de verificado, perfil completo y guiones de video sobre las noticias.',
  ),
  'Debater na Comunidade': (
    'Discuss in the Community',
    'Debatir en la Comunidad',
  ),
  'Debate da matéria': (
    'Story discussion',
    'Debate de la noticia',
  ),
  '1 publicação sobre esta matéria': (
    '1 post about this story',
    '1 publicación sobre esta noticia',
  ),
  '{n} publicações sobre esta matéria': (
    '{n} posts about this story',
    '{n} publicaciones sobre esta noticia',
  ),
  'Diga o que achou ou faça uma pergunta sobre a notícia.': (
    'Say what you think or ask a question about the story.',
    'Di qué te pareció o haz una pregunta sobre la noticia.',
  ),
  'Publicar sobre a matéria': (
    'Post about this story',
    'Publicar sobre la noticia',
  ),
  'Briefing do Bip': (
    'Bip’s briefing',
    'Briefing de Bip',
  ),
  'As notícias do seu dia, em áudio.': (
    'Your day’s news, in audio.',
    'Las noticias de tu día, en audio.',
  ),
  'As principais notícias das últimas 24 horas nos seus tópicos.': (
    'The top news from the last 24 hours in your topics.',
    'Las principales noticias de las últimas 24 horas en tus temas.',
  ),
  'Ouvir o briefing de hoje': (
    'Listen to today’s briefing',
    'Escuchar el briefing de hoy',
  ),
  'O Bip está narrando as notícias. Pode levar alguns minutos.': (
    'Bip is narrating the news. It may take a few minutes.',
    'Bip está narrando las noticias. Puede tardar unos minutos.',
  ),
  'Não deu para preparar o briefing': (
    'Couldn’t prepare the briefing',
    'No se pudo preparar el briefing',
  ),
  'Espere uns minutos e tente de novo.': (
    'Wait a few minutes and try again.',
    'Espera unos minutos e inténtalo de nuevo.',
  ),
  'Nada novo nos seus tópicos': (
    'Nothing new in your topics',
    'Nada nuevo en tus temas',
  ),
  'Siga mais tópicos para ter um briefing todo dia.': (
    'Follow more topics to get a briefing every day.',
    'Sigue más temas para tener un briefing cada día.',
  ),
  'Briefing indisponível agora': (
    'Briefing unavailable right now',
    'Briefing no disponible ahora',
  ),
  'Tente de novo mais tarde.': (
    'Try again later.',
    'Inténtalo de nuevo más tarde.',
  ),
  'Neste briefing': (
    'In this briefing',
    'En este briefing',
  ),
  'Abrir matéria': (
    'Open story',
    'Abrir noticia',
  ),
  'Montar a versão completa': (
    'Build the full version',
    'Crear la versión completa',
  ),
  'Briefing completo no Pro': (
    'Full briefing on Pro',
    'Briefing completo en Pro',
  ),
  'No plano grátis são até 3 notícias por dia. No Pro, até 8.': (
    'The free plan has up to 3 stories a day. Pro has up to 8.',
    'El plan gratis tiene hasta 3 noticias al día. Pro, hasta 8.',
  ),
  'Carregando…': (
    'Loading…',
    'Cargando…',
  ),
};
