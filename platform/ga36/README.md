# Bugs Bunny: Perdido en el Tiempo en la GA36-MB (y notas para la R36S)

Port de **bbtime** (reimplementación nativa del motor de Behaviour, [upstream](https://github.com/sergen213/bugs-bunny-time-linux))
a la **GA36-MB V1.2** (Allwinner A33, 4× Cortex-A7, Mali-400 con Mesa Lima, 512 MiB, panel 640×480 a 59,7 Hz,
goodluckOS / ClonDiClon). Mantenido por MatyMeatBoy en la rama `ga36` de este fork.

**Objetivo: que se vea y se juegue como el PC de 1999**, no como un remaster. El original corría a 640×480 4:3 y
30 Hz; el panel es justo 640×480 4:3, así que en la consola se juega en *Original Fidelity*: mismo campo de visión
(51,28°), texturas filtradas como `bugs.exe` (lineal, sin mipmaps), niebla y orden de transparencias del exe, lógica
a 30 ticks por segundo y **un cuadro dibujado por tick** (sin interpolación ni mejoras de BBLIT). Las mejoras de
BBLIT-Remaster / el modo Enhanced (distancia ×2, haze, cámara en stick derecho, buffer de salto) quedan fuera.

## Instalar

1. Descomprimir el ZIP en la raíz de la partición **HOME** de la microSD (crea `ports/bbtime/` y la entrada de Puppy).
2. Copiar **tu** juego de PC instalado (la carpeta con `Bin`, `Bze`, `Track`, `Speeches`) a `ports/bbtime/lit/Datas/`.
   Probado con la edición española *Bugs Bunny: Perdido en el Tiempo*. El idioma se lee de `Bin/config.pc`.
3. **Ports → Bugs Bunny: Perdido en el Tiempo.** Las partidas de `Bin/Savegame*.dat` se importan la primera vez.

El ZIP no lleva datos del juego. Registro de la última ejecución: `ports/bbtime/user/last-run.log`.

## Cómo está hecho

| Pieza | Qué |
| --- | --- |
| `engine/render/src/renderer_gles2.cpp` | El `Renderer` de GL 3.3 reescrito para **OpenGL ES 2.0**: sin VAO, sin sampler objects, sin `glDrawElementsBaseVertex` (índices absolutos de 32 bits, `GL_OES_element_index_uint`), GLSL ES 1.00 con un programa por combinación de modo (aditivo/ABR, niebla, alpha test, clamp UV) en vez de ramas por uniform. La gamma PC (0,833), el realce ABR3 y la luma ABR2 se **hornean por texel en la CPU** al cargar la escena (la Mali-400 no tiene `pow` barato en mediump). Dibujos seguidos con el mismo estado se **unen en un solo `glDrawElements`** (en orden, sin reordenar transparencias) y los uniforms solo se envían si cambian. NPOT con reescalado si falta `GL_OES_texture_npot` |
| `-DBBTIME_GA36=ON` | Solo el juego: GLES2, sin Vulkan, sin launcher Qt, sin tests |
| `apps/bbtime/main.cpp` | En la GA36 y Original Fidelity no se redibuja si no hubo tick nuevo (30 cuadros/s como el exe; `BBTIME_EVERY_FRAME=1` mide capacidad); overlay apagado (`BBTIME_OVERLAY=1`); **SELECT+START 1 s = salir**; `BBTIME_PROFILE=1` imprime tiempos por fase cada 2 s |
| `engine/core/src/actor.cpp` | El posado de personajes reutiliza los vectores de vértices/índices del cuadro anterior (`bb::recycleMeshes`) en vez de cientos de `malloc` por cuadro |
| `setup-chroot.sh` | Chroot Debian trixie en WSL con `g++-14-arm-linux-gnueabihf` (el motor es C++26: `std::print`) |
| `build.sh` | Compila y prepara `out/stage`: binario + OpenAL Soft en `libarmhf/` y libs de respaldo (libstdc++ 14, FreeType, SDL 3.4.18 de ReKHCoM) en `libarmhf/compat/`. goodluckOS es **más nuevo** que el sysroot (glibc 2.43, Mesa 26.1.8, SDL 3.4.12, libstdc++ GCC 15): se usa el cargador y las libs del firmware primero (si no, `libgallium` pide `GLIBC_2.43`) |
| `launch.sh` | XDG dentro del port, mapeo de mando del firmware, `SDL_VIDEODRIVER=kmsdrm`, OpenAL→ALSA, `/lib/ld-linux-armhf.so.3 --library-path` solo para el proceso (sin exportar `LD_LIBRARY_PATH`); primer arranque: idioma desde `config.pc`, importación de partidas, entrada en `gamelist.xml` (con copia `.antes-bbtime.bak`) |
| `qemu-smoke.sh` | ARMv7 en QEMU con Mesa llvmpipe (GLES2) y video offscreen: capturas de nivel/menú sin consola |
| `usb/prueba*.sh` | Trabajos de USBdiag (cola de la GA36, ver ClonDiClon `docs/usbdiag.md`) |

```sh
# WSL (Ubuntu 22.04) como root
bash platform/ga36/setup-chroot.sh        # una vez
bash platform/ga36/build.sh               # -> out/stage
bash platform/ga36/qemu-smoke.sh "/mnt/d/.../Bugs Bunny Perdido en el Tiempo" L01A 30
```

## Notas para la R36S (RK3326) — qué se lleva tal cual y qué cambia

La R36S también es 640×480 4:3, así que **el mismo enfoque "original" aplica sin cambios de encuadre**. Diferencias:

| Tema | GA36 (A33) | R36S (RK3326) | Qué hacer |
| --- | --- | --- | --- |
| CPU / ABI | Cortex-A7 ARMv7 hard-float | 4× Cortex-A35 **AArch64** | Otro toolchain: `g++-aarch64-linux-gnu` del mismo chroot trixie, `-mcpu=cortex-a35`; mismas fuentes |
| GPU | Mali-400 (Lima): solo GLES 2.0, fragment shader mediump | Mali-G31 (Panfrost): **GLES 3.1/3.2** | `renderer_gles2.cpp` funciona igual; en la R36S se puede probar el renderer GL de escritorio vía GLES3 o subir precisión (highp) en el fragment shader |
| Panel | 59,7 Hz (ajustable por KMS; ver ClonDiClon `docs/pantalla.md`) | ~60 Hz | 30 ticks = 1 cuadro cada 2 refrescos en ambos |
| SDL | SDL 3.4.18 propia (ReKHCoM armhf) | ArkOS/dArkOS traen SDL2; SDL3 propia aarch64 (ReKHCoM `r36s-v0.4-pre` ya la tiene) | Empaquetar SDL3 aarch64 |
| Lanzador | Puppy `.puppy` + ClonDiClon | **PortMaster** (`control.txt`, `gptokeyb`, `$GAMEDIR`) | Script PortMaster; el mando de la R36S va por `SDL_GAMECONTROLLERCONFIG` de PortMaster |
| RAM | 512 MiB | 1 GiB | La R36S podría usar mipmaps / texturas sin reescalar sin problema |
| Audio | ALSA vía OpenAL Soft | ALSA (o PulseAudio en algunos firmwares) | `ALSOFT_DRIVERS` según firmware |

Ideas que se acomodan mejor en la R36S que en la GA36 (anotadas para el futuro):

- Más margen de GPU (G31 ≈ 2–3× Mali-400): `BBTIME_EVERY_FRAME=1` no hace falta en Original, pero permitiría una opción
  "suave" (Enhanced con interpolación a 60 Hz) para quien la quiera, desactivada por defecto.
- Fragment shader `highp`: niebla y `vDist` sin la cuantización de mediump.
- 1 GiB permite precargar el banco de sonido / pistas completas sin tirones de microSD.

## Medido en la GA36 (rc3, USBdiag `usb/prueba2.sh`, schedutil 1,2 GHz)

ms por cuadro dibujado (CPU `draw` = posado + envío GL; `present` = espera de swap/GPU). "Capacidad" = `BBTIME_EVERY_FRAME=1`.

| Escena | fps (ritmo original 30) | draw | pose | present | llamadas GL | capacidad |
| --- | --- | --- | --- | --- | --- | --- |
| L01A | 30,0 fijo | 12,6 | 2,3 | 3,5 | ~245 | ~52 fps |
| Hub LS01 | 30,0 fijo | 16,4 | 2,8 | 4,1 | ~280 (de ~515) | ~40 fps |
| Título | 30,0 fijo | 9,1 | 2,4 | 2,5 | ~145 | — |

Antes (rc1 sin hornear ni lotes): L01A 27,4 ms, título 36 ms; rc2: LS01 27–29 fps con ~530 llamadas. El cuello era el
coste del driver por llamada, no la Mali. Quedan picos sueltos de ~40 ms (`worst`) en cargas/streaming de pistas.

## rc4: 60 fps suave y menú de opciones

- **Menú interno**: mantener **SELECT 2 s** (pausa el juego). Cada mejora de bbtime / BBLIT-Remaster va por separado
  sobre Original Fidelity: imagen Original/Mejorada, 60 fps suave (interpolación entre ticks), límite de FPS
  (30/40/45/50/60), cámara con stick derecho, ayuda de salto, distancia ampliada, logo del título delante, Bugs fuera de
  la piedra, contador FPS, salir. Se guarda en `settings.ini` (`smooth`, `fps_cap`, `far_draw`, ...).
- Mallas opacas agrupadas por estado al cargar (L01A: 242 → 121 llamadas GL) y un solo `glBufferData` de índices por
  cuadro; posado de actores más barato (pool acotado, `interpolatePose` sin doble mezcla).
- Medido (suave, 60 Hz): L01A 59,7 fps, título 59,7 fps, hub LS01 ~45 fps (225 llamadas, ~39 µs de driver Lima cada
  una). `mesa_glthread` y `MESA_NO_ERROR` no cambian nada en goodluckOS.
- Siguiente para LS01: acotar el rango de vértices de los lotes fusionados, quitar el `glClear` de profundidad a mitad
  de cuadro (rango de profundidad partido), menos cortes de lote por niebla.

## rc5: atlas de texturas, 60 fps en todo lo medido

- Lo que cortaba los lotes en LS01 era el cambio de textura (~195 cortes por cuadro). Las texturas de la escena de hasta
  256 texels van a páginas de 1024² con borde de 1 texel replicado (como GL_REPEAT); las mallas con UV dentro de [0, 1]
  dibujan desde la página con UV reescritas en la CPU (varyings a precisión completa, sin `fract` en mediump).
  Captura QEMU idéntica (diferencia máxima 1/255). `BBTIME_NOATLAS=1` lo desactiva.
- Fondo en profundidad [0.5, 1] y escena en [0, 0.5] en vez de un `glClear` de profundidad a mitad de cuadro
  (`BBTIME_MIDCLEAR=1` lo restaura). `BBTIME_SPAN` limita el rango de vértices de un lote fusionado (sin efecto medible).
- Medido (suave): LS01 236 → 84 llamadas, escena 9,5 → 3,7 ms, **59,7 fps** (peor cuadro 16,9 ms); L01A 22 llamadas,
  59,7 fps; título 59,7 fps.

## rc8: capa translúcida en pocos lotes, 60 fps en los 67 niveles

- Sondeo de todos los niveles en la consola (`usb/sondeo-a.sh`, `usb/sondeo-b.sh`, 9 s cada uno, suave): todo a 59,7 fps
  menos el mundo 5 (L05A1 / L05A4 29,9, L05A2 40, L05A3a 44, L05b1 48). Allí 348 de 375 cortes por cuadro estaban en
  la capa translúcida ordenada por triángulo (orden del PC): niebla de zona distinta (148), culling (159) y buffer
  escena / actores (41) entre triángulos vecinos.
- Niebla por vértice: atributo `aFogEnd` (fin de niebla de la malla) y el factor `(fin − dist) / (fin − inicio)` en el
  vertex shader, afín en la profundidad, así que interpolarlo da lo mismo que calcularlo por píxel.
- Caras traseras de las mallas translúcidas de una cara descartadas en la CPU al ordenar (plano por triángulo contra el
  ojo); esos lotes van sin culling de GL (`BBTIME_GPUCULL=1` vuelve al de GL).
- La capa ordenada se copia cada cuadro a un solo buffer de vértices (escena y actores juntos, `glDrawArrays`;
  `BBTIME_NOSORTSTREAM=1` lo desactiva).
- Medido (`usb/perfil-nuevo.sh`): L05A1 375 → 22 llamadas, escena 19,2 → 4,8 ms; L05A1, L05A4, L05A2, L05A3a, L05b1,
  L05c, CC5A, L03A2, LS01, L01A **59,7 fps** (peor cuadro 16,9–22 ms). QEMU: misma imagen salvo lo animado.
- El mismo motor va en la R36S beta2.

## rc9: sin tirones a mitad de partida

- `BBTIME_PROFILE=1` imprime `hitch:` por cada cuadro de más de 40 ms, repartido en tick / música / dibujo / present
  (`usb/tirones.sh`). L02A1, L02C1 y L03A tenían ~85 ms de dibujo en el tick ~132: la primera cara translúcida cocía
  la página 1024² del atlas en modo semitransparente PC (kind 3) sobre la marcha.
- Las texturas que Original va a usar se cuecen al cargar el nivel (páginas del atlas en los tres modos, escena,
  translúcidas y sus animaciones; ~110 ms en QEMU, dentro de la carga), y los 16 programas (aditivo × niebla × alpha
  test) se compilan al iniciar.
- Medido: el tirón desaparece; solo quedan los 2–3 primeros cuadros del nivel, bajo el fundido de entrada.
- Recuadro de cargar / partida nueva cortado por la izquierda: el panel (plantilla 1269, x −1160..1160 a z 2000) sale
  de la habitación del título (pared izquierda en x −1009) y la pared tapa ~30 px tanto con la profundidad lineal del
  PC como con la real, así que el original debería verse igual. rc10: opción "RECUADRO DE PARTIDAS ENTERO" (sí por
  defecto, `title_panel`): el panel se dibuja al 72 % de su profundidad, mismo sitio en pantalla, delante de la pared.

## rc11: botones de la consola en los textos, menú de mejoras

- Los textos del juego nombran los botones de la consola (etiquetas tipo Nintendo de la R36S / GA36: abajo B,
  derecha A, arriba X, izquierda Y): `>D` / `>J` / `>DJ` dan el botón de cada acción (`LitWorld::padLabels`) y los
  guiones de texto se reescriben al cargar con la tabla de offsets rehecha (`padTexts`): en la ayuda "F1" → SELECT,
  "Esc" → START, "Intro" → B, "F4" → SELECT 2s, líneas de F2 / F3 vacías; el PULSA INTRO del título → PULSA START.
- En un nivel START es el Esc del PC (menú de pausa / volver) y SELECT pulsado menos de 0,6 s es F1 (ayuda); en el
  título START sigue siendo el Start del juego.
- Menú SELECT 2 s en dos secciones: MEJORAS BBLIT / BBTIME (imagen mejorada, 60 fps, cámara stick, ayuda de salto,
  distancia, logo, piedra, recuadro de partidas) y PORT (contador, límite de fps, volver, salir). Todas las mejoras
  vienen en NO (= juego original); `extras_v = 2` las apaga una vez en configuraciones de RC anteriores.

## Pendiente

- Lima sí ofrece `npot` y `uint32 indices` en goodluckOS 0.1: el reescalado NPOT queda solo como respaldo.
- R36S: el binario aarch64 (`platform/r36s/build.sh`) pide glibc 2.41; dArkOS/ArkOS traen glibc más vieja, así que habrá que empaquetar cargador + libc propios (como hacía la rc0 de la GA36) y probarlo.
- Si el panel arranca a 55 Hz, el ritmo de 30 ticks no encaja: adoptar el modo KMS a 59,73 Hz de ShiningSource.
- Mapeo de botones del mando de la GA36 contra el layout PS1 (✕ ○ □ △ L1 R1 L2 R2) del juego.
