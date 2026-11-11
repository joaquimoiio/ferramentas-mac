# ferramentas-mac

Ferramentas que eu uso para mudar como o macOS funciona.
Os apps instalados ficam em `~/Applications/Utensílios` (com um atalho em `~/Utensílios`).

## Ferramentas

| Ferramenta | O que faz | Origem |
|---|---|---|
| [MesaTab](MesaTab/) | ⌘+Tab que mostra só as janelas da mesa (Space) atual, com prévia | feito aqui |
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

### Se o ⌘+Tab parar de funcionar

O MesaTab desliga o ⌘+Tab original enquanto está aberto e religa ao sair.
Se ele fechar de forma inesperada, abra de novo, ou restaure o original com:

```bash
~/Applications/Utensílios/MesaTab.app/Contents/MacOS/MesaTab --restore
```

### Limitações

- Janelas minimizadas e apps ocultos (⌘+H) não aparecem, porque não estão visíveis na mesa.
- Em campos de senha o macOS bloqueia a captura de teclado, então o ⌘+Tab não funciona ali.
