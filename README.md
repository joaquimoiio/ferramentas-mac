# ferramentas-mac

Ferramentas que eu uso para mudar como o macOS funciona.
Os apps instalados ficam em `~/Applications/Utensílios` (com um atalho em `~/Utensílios`).

## Ferramentas

| Ferramenta | O que faz | Origem |
|---|---|---|
| [MesaTab](MesaTab/) | ⌘+Tab e Dock que mostram só o que está na mesa (Space) atual | feito aqui |
| [Faxina](Faxina/) | Acha e fecha apps sem janela, servidores esquecidos, travados e o que abre com o Mac | feito aqui |
| [LinearMouse](https://linearmouse.app) | Ajustes de mouse (rolagem, aceleração, botões) | terceiros |

> Por que `~/Applications/Utensílios` e não `~/Utensílios`? Alguns apps (como o LinearMouse)
> só aceitam rodar de dentro de uma pasta chamada `Applications` e se movem sozinhos se não estiverem.

## MesaTab

Substitui o ⌘+Tab do macOS por um que mostra **só as janelas da mesa atual**.
Ao trocar, ele traz a janela daquela mesa, sem pular para outra mesa.

- **Uma entrada por janela**: duas janelas do Chrome aparecem como dois cartões, com o título de cada uma.
  Dá para voltar a agrupar por app no menu (*Mostrar cada janela separada*).
- **Grade dinâmica**: as linhas se equilibram (5 janelas = 3 + 2, 7 = 4 + 3) e os cartões crescem quando há
  poucas janelas. O máximo por linha (3, 4 ou 5) fica em *Janelas por linha* no menu.
- **Prévia das janelas** (opcional): mostra o que está em cada janela. Só aparecem janelas da mesa atual,
  então nada da outra mesa vaza se você abrir o ⌘+Tab compartilhando a tela.

### Permissões

| Permissão | Para quê | Obrigatória? |
|---|---|---|
| Acessibilidade | Capturar o ⌘+Tab, ler o título das janelas e focar a janela certa | Sim |
| Gravação de Tela | Só para as prévias. Sem ela, os cartões mostram o ícone do app | Não |

As prévias ficam só na memória do MesaTab: nada é salvo em disco nem enviado para fora (o app não acessa a internet).
Para desligar, desmarque *Mostrar prévia das janelas* no menu e remova o MesaTab de Gravação de Tela nos Ajustes.

### Atalhos

| Tecla | Ação |
|---|---|
| ⌘+Tab / ⌘+⇧+Tab | Próximo / anterior |
| ← → ↑ ↓ | Navegar (↑ ↓ trocam de linha) |
| Soltar ⌘ ou Enter | Trocar para a janela |
| Esc | Cancelar |
| Q / H (com ⌘ segurado) | Fechar / ocultar o app selecionado |

### Compilar e instalar

Precisa do Xcode (ou das Command Line Tools).

```bash
cd MesaTab
./build.sh install   # compila, instala em ~/Applications/Utensílios e abre
```

Na primeira vez, libere o MesaTab em **Ajustes do Sistema → Privacidade e Segurança → Acessibilidade**.
Ele já se configura para abrir ao iniciar o Mac (dá para desligar no ícone da barra de menus).

### Dock da mesa

Um Dock no lugar do Dock do macOS, separado em três partes:

1. **Apps desta mesa** (bolinha embaixo). Clicar traz a janela dele que está nesta mesa;
   clicar de novo no app que já está na frente alterna entre as janelas dele.
2. **Apps fixos** que não estão nesta mesa, para abrir. Bolinha apagada = aberto em outra mesa.
   Os fixos vêm do Dock do macOS na primeira vez; depois, botão direito → *Manter no Dock* / *Remover do Dock*.
3. **Ocultos e minimizados** (apps não fixos). Clicar mostra o app ou tira a janela da minimização.
4. **Lixeira**. Clicar abre; botão direito → *Esvaziar Lixeira…* (pede confirmação).

Também mostra os badges de notificação (Slack, Discord…) e o nome do app ao passar o mouse.
No menu da barra: ligar/desligar, *Ocultar o Dock automaticamente*, *Mostrar apps fixos* e *Tamanho do Dock*.

No **Mission Control** (3 dedos para cima) e no Exposé do app, o Dock da mesa aparece no lugar do Dock
geral do macOS. A bolinha apagada ("aberto em outra mesa") só aparece se o app tiver janela em outra mesa,
estiver oculto ou minimizado; app rodando sem nenhuma janela fica sem bolinha.

**O que o MesaTab muda no Dock do macOS enquanto o Dock da mesa está ligado:** ocultar automaticamente com
atraso de 1000 s (nunca aparece pelo mouse), na lateral esquerda, sem apps fixos e com ícones de 16 px — o
macOS sempre mostra o Dock dele no Mission Control (e por cima de tudo durante a animação), então ele fica
mínimo e longe do Dock da mesa: no Mission Control sobra só uma tirinha no canto esquerdo. Os apps abertos continuam
nele de propósito (é de lá que vêm os badges). Desligar o Dock da mesa ou sair do MesaTab devolve tudo
exatamente como estava; os valores originais também ficam em `~/Library/Application Support/MesaTab/`.

### Teclado Rapoo: ⌘ direito como AltGr

No teclado Rapoo E9050L (USB `24ae:1008`) a tecla *Alt Gr / cmd* manda Command direito, então ⌘dir+W fechava
a janela em vez de dar `?`. Enquanto o MesaTab está aberto, essa tecla vira Option direito (o AltGr do ABNT:
⌘dir+W = `?`, ⌘dir+Q = `/`). A troca é do próprio macOS (`hidutil`), vale só para esse teclado e é reaplicada
quando o receptor USB reconecta. Sair do MesaTab ou desmarcar *⌘ direito do Rapoo como AltGr* no menu devolve
o ⌘. Para conferir (aparece `HIDKeyboardModifierMappingDst` quando está ligada):

```bash
hidutil property --matching '{"VendorID":0x24ae,"ProductID":0x1008}' --get UserKeyMapping
```

Antes isso era um LaunchAgent separado (`com.joaquim.rapoo-altgr-option`), que parava quando o macOS o desligava
em *Itens de Início → Permitir em segundo plano*.

### Se o ⌘+Tab ou o Dock pararem de funcionar

O MesaTab desliga o ⌘+Tab original e esconde o Dock do macOS enquanto está aberto, e devolve os dois ao sair
(o `--restore` também devolve o ⌘ direito do Rapoo).
Se ele fechar de forma inesperada, abra de novo, ou restaure os originais com:

```bash
~/Applications/Utensílios/MesaTab.app/Contents/MacOS/MesaTab --restore
```

### Diagnóstico

```bash
MesaTab=~/Applications/Utensílios/MesaTab.app/Contents/MacOS/MesaTab
$MesaTab --bench          # velocidade de cada etapa da lista de janelas
$MesaTab --selftest       # troca de mesa e volta, comparando o que cada método enxerga a cada 15 ms
$MesaTab --selftest-tab   # dois ⌘+Tab simulados; tempos de lista, painel, prévias e foco
$MesaTab --selftest-dock  # abre/fecha a Calculadora e abre o Mission Control (com foto da tela)
$MesaTab --film           # filma a parte de baixo da tela quadro a quadro abrindo/fechando o Mission Control
$MesaTab --film --trocar-mesa  # idem, trocando de mesa dentro do Mission Control (estado do Dock em mission-control-desk.txt)
```

Os tempos de cada ⌘+Tab real ficam em `~/Library/Logs/MesaTab/perf.log` (só no seu Mac).

**Dock da mesa preso numa mesa só:** às vezes o macOS prende a barra (que é de todas as mesas) a uma mesa,
e ela some das outras. Cada vez que a barra vai aparecer, o MesaTab confere se ela está na mesa da frente;
se não estiver, cria uma barra nova e registra no `perf.log` (linha `dock: barra presa nas mesas …`).

**Por que a mesa é detectada pelo servidor de janelas e não pelo "que está na tela":** durante a animação
da troca de mesa — e às vezes até segundos depois — o macOS informa janelas da mesa vizinha como "na tela".
O MesaTab pergunta a qual mesa cada janela pertence (mesmo método do AltTab e do yabai).

**Vigia do ⌘+Tab:** a cada 0,25 s (e ao acordar o Mac ou o Dock reiniciar) o MesaTab confere se o ⌘+Tab
nativo voltou e o desliga de novo; também religa a captura de teclado se o macOS a desligou. Cada correção
fica no `perf.log` (linhas `vigia:`). Durante uma atualização do MesaTab (`./build.sh install`) o ⌘+Tab nativo
volta por 1–2 s, porque o app devolve o original ao fechar.

### Limitações

- No ⌘+Tab, janelas minimizadas e apps ocultos (⌘+H) não aparecem (no Dock da mesa, sim).
- O Dock da mesa fica só embaixo da tela principal, e ainda não dá para reordenar arrastando.
- Com o Dock sempre visível, janelas maximizadas ficam por baixo dele (o macOS não reserva espaço para
  ele). Por isso o padrão segue o *ocultar automaticamente* que você já usava no Dock do macOS.
- Em campos de senha o macOS bloqueia a captura de teclado, então o ⌘+Tab não funciona ali.

## Faxina

App de janela (com ícone no Dock) para limpar o que ficou rodando à toa. Nada fecha sozinho: ele mostra, você escolhe.
Não precisa de nenhuma permissão.

| Seção | O que mostra | Ação |
|---|---|---|
| Apps sem janela | Apps fechados no X ou só com janelas minimizadas, com a memória que ocupam | Fechar (igual a ⌘Q) um, os selecionados ou todos |
| Servidores em portas | Seus programas escutando numa porta (vite, `npm run dev`, python, docker…), com a pasta do projeto e há quanto tempo | Abrir no navegador, Encerrar |
| Travados e órfãos | Apps com a roda colorida; processos zumbis; ferramentas de dev (node, python…) que ficaram rodando depois que o terminal fechou | Forçar Encerrar (com confirmação), Encerrar |
| Memória e CPU | Quem mais gasta agora, com os ajudantes somados no app (as abas do Chrome contam como Chrome) | Sair / Encerrar |
| Inicialização | LaunchAgents/Daemons; marca os quebrados (programa apagado) | Desligar/Religar os do seu usuário |
| Exceções | Apps, programas e serviços que o Faxina nunca mostra nem fecha (botão direito → *Nunca mexer em…*) | — |

**Segurança**
- Fechar app é sempre o pedido normal de sair (⌘Q): se tiver algo sem salvar, o próprio app pergunta.
  Se ele não fechar em 10 s, aparece *Forçar…*, que pede confirmação.
- Encerrar processo manda SIGTERM. Se ele não sair em 3 s, aparece *Forçar…*.
- Processos do macOS (`/System`, `/usr/libexec`, `/usr/sbin`…) e de outros usuários nunca aparecem.
- Itens de inicialização globais e do sistema só aparecem para consulta.
- Toda ação fica registrada em `~/Library/Logs/Faxina/faxina.log`.

**Como ele sabe que um app está "sem janela":** nenhuma janela do app está mostrada em mesa alguma.
Entram tanto os apps fechados no X quanto os que só têm janelas minimizadas (marcados *janela minimizada ou escondida*;
apps Electron, como o GitHub Desktop, escondem a janela no X em vez de fechar). As janelas "fantasma" que os apps
guardam fora da tela não contam. Apps ocultos com ⌘H não entram.

### Compilar e instalar

```bash
cd Faxina
./build.sh install     # instala em ~/Applications/Utensílios e abre
```

### Diagnóstico

```bash
F=Faxina/build/Faxina.app/Contents/MacOS/Faxina
$F --list                      # todas as seções em texto
$F --selftest <NomeDoApp> <porta>   # fecha um app sem janela e um servidor pelos mesmos caminhos dos botões
$F --snapshot <pasta>          # desenha cada seção em PNG (fora da tela)
FAXINA_DUMP=/tmp/ui.txt $F     # abre a janela, grava a árvore de views e fecha
```

