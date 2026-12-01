; ****************** specificAim4_motor.s ***************
; Specific Aim 4: The servo motor rotates clockwise for 0.5 s,
;                 counterclockwise for 0.5 s, and then repeats.
;
; Hardware:  servo signal -> PA2   (configured in portAconfig.s)
;            servo power  -> VBUS (5 V) on the LaunchPad, servo GND -> GND
;            (the GPIO pin only supplies the control signal, not motor current)
;
; How a hobby servo is driven:
;   It expects a pulse every 20 ms (50 Hz). The WIDTH of the high pulse
;   sets the position (positional servo, e.g. SG90) or the direction of
;   spin (continuous-rotation servo):
;       ~1.0 ms high  -> clockwise end / spin clockwise
;       ~1.5 ms high  -> center / stopped
;       ~2.0 ms high  -> counterclockwise end / spin counterclockwise
;   We generate that pulse in software using the SysTick busy-wait.
;
; Timing is based on the 16 MHz default system clock
; (same assumption as DELAY10MS in SysTickTimer_Setup.s):
;   1 ms = 16,000 ticks,  20 ms = 320,000 ticks
;
; If the servo turns the "wrong" way, swap SERVO_CW and SERVO_CCW.
; If it doesn't swing far enough, try 8000 (0.5 ms) and 40000 (2.5 ms).


	THUMB


; ************ GPIO EQU directives *************
GPIO_PORTA_PA2      EQU 0x40004010   ; bit-specific address for PA2 only
                                     ; (0x40004000 + (0x04 << 2))
SERVO_PIN           EQU 0x04         ; PA2

; ************ Servo timing (16 MHz clock) *************
SERVO_PERIOD        EQU 320000       ; 20 ms frame
SERVO_CW            EQU 16000        ; 1.0 ms pulse -> clockwise
SERVO_CENTER        EQU 24000        ; 1.5 ms pulse -> center / stop
SERVO_CCW           EQU 32000        ; 2.0 ms pulse -> counterclockwise
FRAMES_HALF_SEC     EQU 25           ; 25 frames x 20 ms = 0.5 s


; *********************************************************************
; *************************** CODE AREA IN ROM ************************
; *********************************************************************
	AREA    SA4CodeArea, CODE, READONLY, ALIGN=2		; Flash ROM



	EXPORT	specificAim4_motor
	EXPORT	Servo_Hold              ; reusable by Specific Aim 5 (point at winner)
	IMPORT	SysTick_Wait




; ******************** specificAim4_motor ********************
; Rotates CW for 0.5 s, CCW for 0.5 s, forever.
; Input:  none
; Output: none (never returns -- same style as Aims 1 and 2)
specificAim4_motor
	PUSH	{R4, LR}

Aim4_Loop
	; ---- clockwise for 0.5 s ----
	LDR	R0, =SERVO_CW
	MOV	R1, #FRAMES_HALF_SEC
	BL	Servo_Hold

	; ---- counterclockwise for 0.5 s ----
	LDR	R0, =SERVO_CCW
	MOV	R1, #FRAMES_HALF_SEC
	BL	Servo_Hold

	B	Aim4_Loop               ; repeat forever

	POP	{R4, LR}                ; (not reached)
	BX	LR



; ******************** Servo_Hold ********************
; Sends R1 frames of the servo signal (each frame = 20 ms) with a high
; pulse of R0 ticks, so the servo is driven to / spins toward that
; position for R1 x 20 ms.
; Input:  R0 = high-pulse width in SysTick ticks (e.g. SERVO_CW, SERVO_CCW)
;         R1 = number of 20 ms frames to send (25 = 0.5 s)
; Output: none
; Modifies: R0, R1, R3 (R4-R7 are saved/restored)
; Function Calls: SysTick_Wait (clobbers R0, R1, R3)
Servo_Hold
	PUSH	{R4-R7, LR}
	CMP	R1, #0
	BEQ	Servo_Hold_Done         ; nothing to do

	MOV	R4, R0                  ; R4 = high time (ticks)
	MOV	R5, R1                  ; R5 = frames remaining
	LDR	R6, =GPIO_PORTA_PA2     ; R6 = PA2 data address
	LDR	R7, =SERVO_PERIOD
	SUB	R7, R7, R4              ; R7 = low time = 20 ms - high time

Servo_Hold_Loop
	; signal high for the pulse width
	MOV	R0, #SERVO_PIN
	STR	R0, [R6]
	MOV	R0, R4
	BL	SysTick_Wait

	; signal low for the rest of the 20 ms frame
	MOV	R0, #0
	STR	R0, [R6]
	MOV	R0, R7
	BL	SysTick_Wait

	SUBS	R5, R5, #1
	BNE	Servo_Hold_Loop

Servo_Hold_Done
	POP	{R4-R7, LR}
	BX	LR


	ALIGN
	END
