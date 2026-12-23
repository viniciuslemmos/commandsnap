[English](CONTRIBUTING.md) · [Português](CONTRIBUTING.pt-BR.md) · **Español**

# Cómo contribuir a CommandSnap

Los informes de errores, las ideas, las traducciones y el código son bienvenidos, en español, inglés o portugués.

## Errores e ideas

[Abre una issue](https://github.com/viniciuslemmos/commandsnap/issues/new/choose), después de comprobar que no exista ya una igual. Las issues son públicas; asegúrate de que tus capturas de pantalla no muestren nada privado.

## Seguridad

Si encuentras un problema de seguridad o privacidad, no abras una issue. Escribe a contato@artmidiasolucoes.com.br para que se corrija antes de hacerse público.

## Código

Para cualquier cosa que no sea una corrección pequeña, abre antes una issue, para acordar el enfoque antes de que le dediques tiempo.

1. Haz un fork del repositorio y crea una rama.
2. Compila y abre la app como se describe en el [README](README.es.md#compilar).
3. Haz tu cambio y ejecuta `swift test`.
4. Abre un pull request y explica qué cambia y por qué.

Qué esperamos:

- **Interfaz nativa.** Usa los componentes de Apple y sigue el comportamiento que la gente espera en un Mac.
- **Tres idiomas.** Todo el texto de la interfaz va en `Resources/Localizable.xcstrings`, en inglés, portugués y español. Una prueba falla si falta alguna traducción. Si no hablas uno de ellos, pide ayuda en el pull request.
- **Inglés** en el código, los comentarios y los mensajes de commit.
- **Núcleo y app separados.** La lógica que no depende de la interfaz va en `CommandSnapCore`, con pruebas.
- **Privacidad.** Las capturas nunca salen del Mac.
- **Pocas dependencias.** Comenta cualquier dependencia nueva en una issue antes.

## Acuerdo de Licencia de Contribución

Antes de que aceptemos tu primer pull request, debes aceptar el [Acuerdo de Licencia de Contribución](docs/legal/CLA.es.md). Conservas los derechos sobre tu trabajo y permites que se use en CommandSnap, incluso en una edición de pago. Lo que aceptemos en la edición pública seguirá disponible como código abierto.

Para aceptarlo, publica este comentario en tu pull request:

> I have read the CommandSnap Contributor License Agreement, version 1.0, and I agree to it.

Solo hace falta hacerlo una vez por cada versión del acuerdo.

## Tu propia versión

Puedes distribuir una versión modificada bajo la [GPLv3](LICENSE), con otro nombre y otro icono. Consulta la [política de uso de la marca](docs/legal/TRADEMARKS.es.md).
