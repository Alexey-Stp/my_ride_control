# VirtualCog Bridge

An iPhone app that sits between a rider's smart trainer and shifters on one side and a training app on the other, so the training app gets virtual shifting on a single-speed Cog setup.

## Language

### Devices and apps

**Bridge**:
The iPhone app that connects to the Real Trainer and the Shifters and presents itself to the External App as the Virtual Trainer.
_Avoid_: MITM, proxy, relay app

**Real Trainer**:
The physical smart trainer the bike is mounted on (a Zwift Hub One).
_Avoid_: smart trainer (unqualified), hub, device

**Virtual Trainer**:
The smart trainer the Bridge presents to the External App, standing in for the Real Trainer.
_Avoid_: fake trainer, emulated trainer, peripheral

**External App**:
The training app the rider rides in, connected to the Virtual Trainer, such as Wahoo SYSTM or MyWhoosh.
_Avoid_: client, host app, game

**Shifter**:
Any input that produces Shifts: a Zwift Click, the Di2's hood-top buttons (or its main levers, when the rider has set them aside for the trainer), or the Bridge's on-screen +/− buttons.
_Avoid_: controller, remote, Zwift Play

**Cog**:
The physical single-speed cog on the Real Trainer; it never changes.
_Avoid_: using "cog" for the Virtual Gear

**Known Device**:
A Real Trainer or Shifter the Bridge has used before and reconnects to by itself; the rider can forget it.
_Avoid_: paired device (pairing is the iPhone's own Bluetooth pairing, which only the Di2 needs), saved device

### Shifting

**Virtual Gear**:
The rider's current gear, a number from 1 to 24 (1 easiest, 24 hardest) that stands for a gear ratio. In SIM the Real Trainer resists as if the bike were in that gear. In ERG it has no effect until SIM resumes.
_Avoid_: gear (unqualified), level, grade offset

**Shift**:
One step of the Virtual Gear: up is one gear harder, down is one gear easier.
_Avoid_: click, press

**App Shifting**:
An External App's own virtual shifting, such as MyWhoosh's MyShift, which changes the grade the app sends. It stays off while the Bridge is used, so the Virtual Gear is the only gearing.
_Avoid_: virtual shifting (unqualified), MyShift as a general term

**Control Mode**:
How the External App is currently asking the trainer to resist, judged by the last command it sent rather than by what the app calls its mode: ERG (hold a target power) or SIM (simulate a road grade). An ERG target of 0 W, a Reset and a Stop each count as SIM on a flat road. SYSTM's "Level mode" is SIM.
_Avoid_: workout mode, trainer mode, LEVEL, an app's own mode names
