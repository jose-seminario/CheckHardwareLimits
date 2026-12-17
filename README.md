# TECHMONSTER // Check-HardwareLimits

Auditor interactivo de hardware y BIOS **100 % de solo lectura** para **Windows 10 y Windows 11**. Diseñado en formato vertical para comprobar en tiempo real si tu BIOS está limitando la memoria RAM, el procesador o la tarjeta gráfica antes de entrar a configurarla, y verificar las mejoras reales después de aplicar los ajustes.

## Seguridad y privacidad

- **Cero modificaciones al sistema**: no edita el Registro de Windows, no instala dependencias ni cambia configuraciones.
- **Solo lectura en tiempo real (CIM/WMI)**: consulta directamente sensores y propiedades de Windows (`Get-CimInstance`, `powercfg /getactivescheme` y lectura pasiva `nvidia-smi -q` si está disponible).
- **Baseline local**: genera únicamente `bios_baseline.json` en la misma carpeta del script para comparar el antes y el después.

## Qué audita (alineado al flujo BIOS completo)

| Componente | Qué verifica en tiempo real | Alerta / Recomendación BIOS (`Supr` o `F2`) |
| :--- | :--- | :--- |
| **Memoria RAM** | `ConfiguredClockSpeed` vs. `Speed`, capacidad y módulos (Single/Dual/Quad Channel) | Alerta `[LIMITADO]` si es **DDR4 ≤ 2400 MHz** o **DDR5 ≤ 4800 MHz**, o Single Channel. Sugiere **XMP** (Intel) o **EXPO / DOCP** (AMD) sin tocar voltajes. |
| **GPU, CSM y VRAM PCI** | GPU dedicada, firmware (`UEFI` vs. `Legacy / CSM`) y bloque BAR1 / PCI VRAM | Detecta si el bloque VRAM PCI está capado a **256 MB** (sin falso positivo por ventanas combinadas). Indica: apagar **CSM** -> encender **Above 4G Decoding** -> activar **Resizable BAR / SAM**. |
| **CPU y Energía** | Marca (Intel/AMD), reloj efectivo en tiempo real, reloj base y plan de energía | Sugiere **Turbo Power Limits** (Intel) o **PBO** (AMD) sin tocar voltajes, y avisa si Windows está en **Economizador**. |

## Opciones del menú interactivo

Navega con las flechas **`↑` / `↓` + `Enter`** o usa las teclas directas **`1`**, **`2`**, **`3`**, **`Q`**:

1. **`[1] ANTES DE LA BIOS`**: Escanea el equipo en tiempo real, muestra los frenos `[LIMITADO]` con la guía exacta para tu CPU/BIOS y guarda `bios_baseline.json`.
2. **`[2] DESPUÉS DE LA BIOS`**: Tras guardar cambios con **`F10`** en la BIOS y volver a Windows, compara `bios_baseline.json` contra el estado actual resaltando en verde las mejoras.
3. **`[3] MONITOR EN VIVO`**: Refresca en consola cada segundo la frecuencia activa del CPU, carga, RAM, plan de energía, UEFI y estado de Resizable BAR.

## Ejecución rápida

1. Extrae todos los archivos de `CheckHardwareLimits.zip` en una misma carpeta.
2. Haz doble clic en **`Ejecutar-CheckHardwareLimits.bat`** (el lanzador ejecuta el script con `-ExecutionPolicy Bypass` para evitar el bloqueo de scripts descargados de Windows).

Alternativa manual desde PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Check-HardwareLimits.ps1
```
