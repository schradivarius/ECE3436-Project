; ****************** specificAim3_buzzer.s ***************
; Specific Aim 3: The buzzer plays three different tones in succession
;                 for 0.5 s each (then repeats).
;
; Hardware:  passive buzzer + -> PD2, buzzer - -> GND  (see portDconfig.s)
;
; A PASSIVE buzzer only makes sound if we feed it a square wave, so we
; toggle PD2 high/low at the tone frequency using the SysTick busy-wait.
;
; Timing is based on the 16 MHz default system clock:
;   half-period (ticks) = 16,000,000 / (2 x frequency)


	THUMB


; ************ GPIO EQU directives *************
GPIO_PORTD_PD2      EQU 0x40007010   ; bit-specific address for PD2 only
                                     ; (0x40007000 + (0x04 << 2))
BUZZER_PIN          EQU 0x04         ; PD2

; ************ Tones (half-period in ticks @ 16 MHz) *************
TONE_C5             EQU 15296        ; 523 Hz
TONE_E5             EQU 12139        ; 659 Hz
TONE_G5             EQU 10204        ; 784 Hz
TONE_TIME_MS        EQU 500          ; 0.5 s per tone

	
; *********************************************************************
; *************************** CODE AREA IN ROM ************************
; *********************************************************************
	AREA    SA3CodeArea, CODE, READONLY, ALIGN=2		; Flash ROM
		  
		  

	EXPORT	specificAim3_buzzer
	EXPORT	Buzzer_Tone             ; reusable by Specific Aim 5
	IMPORT	SysTick_Wait
		
		
		
		
; ******************** specificAim3_buzzer ********************
; Plays C5, E5, G5 for 0.5 s each, forever.
; Input:  none
; Output: none (never returns -- same style as Aims 1, 2 and 4)
specificAim3_buzzer
	PUSH	{R4, LR}

Aim3_Loop
	LDR	R0, =TONE_C5
	MOV	R1, #TONE_TIME_MS
	BL	Buzzer_Tone

	LDR	R0, =TONE_E5
	MOV	R1, #TONE_TIME_MS
	BL	Buzzer_Tone

	LDR	R0, =TONE_G5
	MOV	R1, #TONE_TIME_MS
	BL	Buzzer_Tone

	B	Aim3_Loop               ; repeat forever

	POP	{R4, LR}                ; (not reached)
	BX	LR



; ******************** Buzzer_Tone ********************
; Plays a square wave on the buzzer for a given amount of time.
; Input:  R0 = half-period in SysTick ticks (16,000,000 / (2 x freq))
;         R1 = duration in ms
; Output: none
; Modifies: R0-R3 (R4-R6 are saved/restored)
; Function Calls: SysTick_Wait (clobbers R0, R1, R3)
;
; # of full cycles = duration_ms x 16000 / (2 x half-period)
;                  = duration_ms x 8000 / half-period
Buzzer_Tone
	PUSH	{R4-R6, LR}
	MOV	R4, R0                  ; R4 = half-period (ticks)
	LDR	R2, =8000
	MUL	R5, R1, R2              ; R5 = duration_ms x 8000
	UDIV	R5, R5, R4              ; R5 = number of cycles
	CMP	R5, #0
	BEQ	Buzzer_Tone_Done

	LDR	R6, =GPIO_PORTD_PD2     ; R6 = PD2 data address

Buzzer_Tone_Loop
	MOV	R0, #BUZZER_PIN         ; PD2 high
	STR	R0, [R6]
	MOV	R0, R4
	BL	SysTick_Wait

	MOV	R0, #0                  ; PD2 low
	STR	R0, [R6]
	MOV	R0, R4
	BL	SysTick_Wait

	SUBS	R5, R5, #1
	BNE	Buzzer_Tone_Loop

Buzzer_Tone_Done
	POP	{R4-R6, LR}
	BX	LR


	ALIGN
	END
