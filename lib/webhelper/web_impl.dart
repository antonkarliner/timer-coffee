import 'package:web/web.dart' as web;

final document = web.document;

void setPageLanguage(String locale, String description) {
  document.documentElement?.setAttribute('lang', locale.replaceAll('_', '-'));
  document
      .querySelector('meta[name="description"]')
      ?.setAttribute('content', description);
}
