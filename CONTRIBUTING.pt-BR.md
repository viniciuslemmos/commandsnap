[English](CONTRIBUTING.md) · **Português** · [Español](CONTRIBUTING.es.md)

# Como contribuir com o CommandSnap

Relatos de erros, ideias, traduções e código são bem-vindos, em português, inglês ou espanhol.

## Erros e ideias

[Abra uma issue](https://github.com/viniciuslemmos/commandsnap/issues/new/choose), depois de conferir se já não existe uma igual. As issues são públicas; confira se as suas capturas de tela não mostram nada particular.

## Segurança

Se encontrar um problema de segurança ou privacidade, não abra uma issue. Escreva para contato@artmidiasolucoes.com.br, para que ele seja corrigido antes de se tornar público.

## Código

Para qualquer coisa além de uma correção pequena, abra uma issue antes, para combinarmos o caminho antes de você investir seu tempo.

1. Faça um fork do repositório e crie um branch.
2. Compile e abra o app como descrito no [README](README.pt-BR.md#compilar).
3. Faça a sua alteração e rode `swift test`.
4. Abra um pull request explicando o que muda e por quê.

O que esperamos:

- **Interface nativa.** Use os componentes da Apple e siga o comportamento que as pessoas esperam em um Mac.
- **Três idiomas.** Todo texto da interface fica em `Resources/Localizable.xcstrings`, em inglês, português e espanhol. Um teste falha se faltar alguma tradução. Se você não fala um deles, peça ajuda no pull request.
- **Inglês** no código, nos comentários e nas mensagens de commit.
- **Núcleo e app separados.** A lógica que não depende da interface fica no `CommandSnapCore`, com testes.
- **Privacidade.** As capturas nunca saem do Mac.
- **Poucas dependências.** Converse sobre qualquer dependência nova em uma issue antes.

## Contrato de Licença de Contribuição

Antes de aceitarmos o seu primeiro pull request, você precisa concordar com o [Contrato de Licença de Contribuição](docs/legal/CLA.pt-BR.md). Você continua com os direitos sobre o seu trabalho e permite que ele seja usado no CommandSnap, inclusive em uma edição paga. O que aceitarmos na edição pública continua disponível como código aberto.

Para concordar, publique este comentário no seu pull request:

> I have read the CommandSnap Contributor License Agreement, version 1.0, and I agree to it.

Só é preciso fazer isso uma vez para cada versão do contrato.

## A sua própria versão

Você pode distribuir uma versão modificada sob a [GPLv3](LICENSE), com outro nome e outro ícone. Veja a [política de uso da marca](docs/legal/TRADEMARKS.pt-BR.md).
