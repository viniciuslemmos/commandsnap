<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/CommandSnap_Logo_Invertido.png">
    <img src="docs/brand/CommandSnap_Logo_Principal.png" alt="CommandSnap" width="420">
  </picture>
</h1>

**Capture sem limites.** Captura de tela para Mac: nativa, leve e de código aberto.

> Em desenvolvimento inicial. Ainda não há instalador; é preciso compilar.

## Recursos

- Captura de tela inteira, área ou janela
- Atalhos globais e menu na barra de menus
- Miniatura flutuante para editar, copiar, salvar ou arrastar para outro app
- Editor com setas, linhas, formas, texto, numeração, desfoque e recorte
- Anotações sempre editáveis: reabra uma captura recente e continue de onde parou
- Histórico local, com o app e a janela de origem de cada captura

| Atalho | Ação |
|---|---|
| ⇧⌘3 | Capturar a tela onde está o ponteiro |
| ⇧⌘4 | Capturar uma área |
| ⇧⌘5 | Capturar uma janela |

Durante a seleção, **Espaço** alterna entre área e janela, e **Esc** cancela.

São os mesmos atalhos da captura nativa, que tem prioridade. Para usá-los no CommandSnap, abra **Ajustes do Sistema › Teclado › Atalhos de Teclado… › Capturas de Tela** e desmarque os atalhos do macOS.

## Editor

| Tecla | Ferramenta | Tecla | Ferramenta |
|---|---|---|---|
| V | Selecionar | T | Texto |
| A | Seta | N | Numeração |
| L | Linha | B | Desfoque |
| R | Retângulo | C | Recortar |
| O | Elipse | | |

- **Shift** ao desenhar mantém quadrados, círculos e ângulos de 45°.
- No texto, **Return** conclui e **Shift + Return** quebra a linha. Dois cliques com Selecionar editam de novo.
- **⌘C** copia, **⌘S** salva e **⌘Z** desfaz.

## Compilar

Requer macOS 14 ou mais novo para usar e Xcode 26 ou mais novo para compilar.

```sh
scripts/build-app.sh
open build/CommandSnap.app
```

Na primeira vez, ative o CommandSnap em **Ajustes do Sistema › Privacidade e Segurança › Gravação de Tela e Áudio do Sistema** e abra o app novamente.

Para rodar os testes: `swift test`.

## Onde ficam os arquivos

- **Prints salvos:** `~/Imagens/CommandSnap` (`~/Pictures/CommandSnap` no Terminal)
- **Histórico:** `~/Library/Application Support/CommandSnap/Captures`

O histórico guarda automaticamente as 100 capturas mais recentes, sem criptografia própria. As imagens originais ficam nele sem as anotações, inclusive as partes que você desfocou ou recortou; a imagem copiada ou salva pelo editor não contém essas partes. Para apagá-lo, use **Apagar histórico…** no menu. O app não envia nada pela internet.

## Estrutura

- `Sources/CommandSnapCore`: modelo, histórico e exportação, sem interface
- `Sources/CommandSnap`: app para macOS

## Próximos passos

- OCR, fixar print na tela, preferências, instalador e atualizações automáticas

## Licença

O código usa a licença [GPLv3](LICENSE). O nome, o logotipo e o ícone do CommandSnap não fazem parte dessa licença. Os arquivos da marca estão em [docs/brand](docs/brand).
