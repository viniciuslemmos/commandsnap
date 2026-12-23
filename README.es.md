[English](README.md) · [Português](README.pt-BR.md) · **Español**

<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/CommandSnap_Logo_Invertido.png">
    <img src="docs/brand/CommandSnap_Logo_Principal.png" alt="CommandSnap" width="420">
  </picture>
</h1>

**Captura sin límites.** Capturas de pantalla para Mac: nativas, ligeras y de código abierto.

**[Descargar para Mac](https://github.com/viniciuslemmos/commandsnap/releases/latest)** · Gratis. macOS 14 o posterior, Apple Silicon e Intel.

![Editor de CommandSnap con una captura anotada](docs/images/editor-es.webp)

## Funciones

- Captura de toda la pantalla, un área o una ventana
- Atajos globales y menú en la barra de menús
- Capturas fijadas en la pantalla, flotando sobre las demás ventanas
- Copia de texto de cualquier parte de la pantalla, leído en el propio Mac con el reconocimiento de texto de Apple
- Miniatura flotante para editar, copiar, guardar o arrastrar a otra app
- Editor con flechas, líneas, formas, texto, numeración, desenfoque y recorte
- Anotaciones siempre editables: vuelve a abrir una captura reciente y continúa donde la dejaste
- Historial local, con la app y la ventana de origen de cada captura
- Ajustes de atajos, carpeta de capturas, tamaño del historial y apertura al iniciar sesión
- Inglés, portugués y español, según el idioma de tu Mac

| Atajo | Acción |
|---|---|
| ⇧⌘3 | Capturar la pantalla donde está el puntero |
| ⇧⌘4 | Capturar un área |
| ⇧⌘5 | Capturar una ventana |
| ⇧⌘2 | Copiar el texto de un área |

Puedes cambiarlos en **Ajustes… › Atajos**, en el menú de la barra de menús.

Durante la selección, **Espacio** alterna entre área y ventana, y **Esc** cancela.

Los atajos predeterminados de captura son los mismos de las capturas nativas de macOS, que tienen prioridad. Para usarlos en CommandSnap, abre **Ajustes del Sistema › Teclado › Atajos de teclado… › Capturas de pantalla** y desactiva los de macOS.

## Editor

| Tecla | Herramienta | Tecla | Herramienta |
|---|---|---|---|
| V | Seleccionar | T | Texto |
| A | Flecha | N | Numeración |
| L | Línea | B | Desenfoque |
| R | Rectángulo | C | Recortar |
| O | Elipse | | |

- Mantén pulsada **Mayúsculas** al dibujar para obtener cuadrados, círculos y ángulos de 45°.
- En el texto, **Intro** termina y **Mayúsculas + Intro** inserta un salto de línea. Haz doble clic con Seleccionar para volver a editarlo.
- Las flechas tienen cuatro estilos: recta, doble, curva y afinada. Arrastra el control central de la flecha curva para doblarla.
- Usa el zoom con los controles de la barra inferior, con el gesto de pellizcar o con **⌘ + desplazamiento**. **⌘0** muestra el tamaño real y **⌘9** ajusta a la ventana.
- **⌘C** copia, **⌘S** guarda y **⌘Z** deshace. **Listo** (**⌘Intro**) cierra el editor y devuelve la miniatura con tus cambios.

## Copiar texto

Pulsa **⇧⌘2** y selecciona un área para copiar su texto; la imagen no se guarda en el historial. En una captura ya hecha, haz clic en **Seleccionar texto** en la miniatura o en el editor (**⇧⌘C**), arrastra sobre las palabras que quieras y pulsa **⌘C**. Las partes desenfocadas y recortadas no se pueden seleccionar. En capturas muy grandes, la selección puede detenerse en el límite de la parte donde empezó; **Copiar todo** copia el texto completo.

La primera vez que se abre CommandSnap, y de nuevo tras una actualización de macOS, el sistema prepara el reconocimiento de texto en segundo plano, lo que puede tardar unos minutos. Después, la lectura tarda alrededor de un segundo o menos en la mayoría de las selecciones.

## Fijar en la pantalla

Haz clic en **Fijar miniatura** para mantener la miniatura en la pantalla después de copiar o guardar, hasta que la cierres. Arrástrala por el borde para moverla.

Para mantener la propia captura por encima de las demás ventanas, haz clic en **Fijar en la pantalla** en el editor. No le quita el foco a la app que estás usando.

- Arrastra para moverla. Desplázate, pellizca o arrastra un borde para cambiar el tamaño.
- Haz clic con el botón derecho para copiar, guardar, editar, ver en tamaño real o cambiar la opacidad.
- Con doble clic se edita, y la X la cierra. **Cerrar capturas fijadas**, en el menú de la barra de menús, las cierra todas.

## Instalar

1. Descarga el archivo `.dmg` de la [versión más reciente](https://github.com/viniciuslemmos/commandsnap/releases/latest) y ábrelo.
2. Arrastra CommandSnap a **Aplicaciones** y ábrelo desde ahí. Aparece en la barra de menús.
3. Cuando macOS lo pida, activa CommandSnap en **Ajustes del Sistema › Privacidad y seguridad › Grabación de pantalla y del audio del sistema** y vuelve a abrir la app.

La app está firmada y verificada por Apple. Puede buscar nuevas versiones por sí sola, si lo permites, o cuando elijas **Buscar actualizaciones…** en el menú.

## Compilar

Funciona en macOS 14 o posterior. Para compilar se necesita Xcode 26 o posterior.

```sh
scripts/build-app.sh
open build/CommandSnap.app
```

La primera vez, activa CommandSnap en **Ajustes del Sistema › Privacidad y seguridad › Grabación de pantalla y del audio del sistema** y vuelve a abrir la app.

Para ejecutar las pruebas: `swift test`. Para crear el instalador, consulta [Releasing](docs/RELEASING.md) (en inglés).

## Dónde se guardan los archivos

- **Capturas guardadas:** `~/Imágenes/CommandSnap` (`~/Pictures/CommandSnap` en Terminal), o la carpeta que elijas en Ajustes
- **Historial:** `~/Library/Application Support/CommandSnap/Captures`

El historial conserva automáticamente las 100 capturas más recientes (puedes elegir de 10 a 500 en Ajustes), sin cifrado propio. Guarda las imágenes originales sin las anotaciones, incluidas las partes que desenfocaste o recortaste; las imágenes copiadas o guardadas desde el editor no contienen esas partes. Para borrarlo, usa **Eliminar historial…** en el menú. Tus capturas nunca salen de tu Mac: lo único que la app hace por internet es buscar nuevas versiones, en las versiones publicadas y si lo permites.

## Estructura del proyecto

- `Sources/CommandSnapCore`: modelo, historial y exportación, sin interfaz
- `Sources/CommandSnap`: la app para macOS
- `Resources/Localizable.xcstrings`: textos de la interfaz en los tres idiomas

## Cómo contribuir

Los informes de errores, las ideas, las traducciones y el código son bienvenidos. Consulta la [guía de contribución](CONTRIBUTING.es.md).

## Licencia

El código se distribuye bajo la licencia [GPLv3](LICENSE). El nombre, el logotipo y el icono de CommandSnap no están cubiertos por esa licencia; consulta la [política de uso de la marca](docs/legal/TRADEMARKS.es.md). Las actualizaciones automáticas usan [Sparkle](https://sparkle-project.org), con licencia MIT. Los archivos de la marca están en [docs/brand](docs/brand).
