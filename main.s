;****************** main.s ***************
; Program written by: Group 20 -- Minh Pham, Abheek Satishkumar, Caleb Schrader
; Date Created: 11/10/2026
; Last Modified: 12/03/2026
; Brief description of the program:
;   Specific Aim 5 -- Two-Player Rhythm Duel.
;   After reset the middle LED blinks: press SW1 (on the LaunchPad) to start.
;   A new RANDOM 5-8 s rhythm is made each round (seeded by exactly how long
;   SW1 was held) and played on the buzzer (middle LED flashes each beat). When the green GO LED (PB3) turns ON, both players tap the rhythm
;   back on their own button at the same time. Each player's LED lights
;   while their button is held. The time between consecutive taps is
;   compared to the original rhythm; the smaller total error wins.
;   The servo turns toward the winner's button and the winner's LED blinks
;   (all 3 LEDs blink + servo stays home on a tie). Press SW1 to play again.
;   SW1 also restarts the round at ANY time (during the rhythm or tapping).
;
; Hardware map:
;   PB0 = Player 1 LED     PB1 = middle/status LED     PB2 = Player 2 LED
;   PB3 = green GO LED (on = start tapping)
;   PC4 = Player 1 button  PC5 = Player 2 button  (active low, pull-ups)
;   PD2 = passive buzzer   PA2 = servo signal
;   PF4 = SW1 on the LaunchPad = START / RESTART (already wired on board)
;
; Servo note: the MG90S used here is the CONTINUOUS-ROTATION (360) version.
;   It can't be told "go to position X" -- the pulse width only sets speed
;   and direction (1.5 ms = stop). So the program keeps track of how far it
;   has turned (ServoOffset, in 20 ms steps) and turns it back the same
;   amount before every round. "Home" = where it was at first power-up.
	
		THUMB
				
 ; ********************************************************************
 ; ********************* EQU Label Definitions ************************
 ; ********************************************************************

; Port F Data registers
GPIO_PORTF_DATA_R  	EQU 0x400253FC	; to read all bits on Port F
GPIO_PORTF_DATA_INS	EQU	0x40025044	; read input pins on Port F
GPIO_PORTF_DATA_OUT	EQU	0x40025038	; write to output pins on Port F

; Bit-specific data addresses (base + (pin mask << 2))
LEDS_ALL_ADDR       EQU 0x4000503C  ; PB0-PB3 (all LEDs incl. green)
LED_MID_ADDR        EQU 0x40005008  ; PB1 only
LED_GO_ADDR         EQU 0x40005020  ; PB3 only (green GO LED)
LEDS_PLAYER_ADDR    EQU 0x40005014  ; PB0 + PB2 only
BUTTONS_ADDR        EQU 0x400060C0  ; PC4 + PC5 only
SW1_ADDR            EQU 0x40025040  ; PF4 only (on-board SW1)
NVIC_ST_CURRENT_R   EQU 0xE000E018  ; SysTick current value (extra randomness)

LED_P1              EQU 0x01        ; PB0
LED_MID             EQU 0x02        ; PB1
LED_P2              EQU 0x04        ; PB2
LED_GO              EQU 0x08        ; PB3
LED_ALL             EQU 0x07
BTN_P1              EQU 0x10        ; PC4 (0 = pressed)
BTN_P2              EQU 0x20        ; PC5 (0 = pressed)
SW1                 EQU 0x10        ; PF4 (0 = pressed)

; Timing (16 MHz system clock)
TICK_1MS            EQU 16000       ; SysTick ticks in 1 ms

; Rhythm / game settings
N_NOTES             EQU 8           ; beats in the rhythm (= taps per player)
N_INTERVALS         EQU (N_NOTES-1) ; gaps between beats
RHYTHM_MIN_MS       EQU 5000        ; random rhythm total must be 5-8 s
RHYTHM_MAX_MS       EQU 8000
BEEP_MS             EQU 150         ; length of each beep (multiple of 10)
GAME_TONE           EQU 10000       ; 800 Hz (half-period ticks) -- 8 full cycles = exactly 10 ms
WIN_TONE            EQU 6079        ; 1316 Hz (half-period ticks)
DEBOUNCE_MS         EQU 30          ; ignore button for 30 ms after a change
START_TIMEOUT       EQU 10000       ; give up if nobody taps within 10 s
IDLE_TIMEOUT        EQU 3000        ; round ends 3 s after the last tap
MISS_PENALTY        EQU 2000        ; ms of error per missing tap interval

; Continuous-rotation servo (pulse width = speed/direction, not position)
SERVO_STOP          EQU 24000       ; 1.5 ms -> stopped
                                    ;  (if it creeps when it should be still,
                                    ;   nudge this up/down by ~100-300)
SERVO_SPIN_CW       EQU 20800       ; 1.3 ms -> slow clockwise   (toward P1)
SERVO_SPIN_CCW      EQU 27200       ; 1.7 ms -> slow counterclockwise (toward P2)
SPIN_FRAMES         EQU 15          ; turn for 15 x 20 ms = 0.3 s toward winner
                                    ;  (raise/lower to turn more/less)
SERVO_MAGIC         EQU 0x5E7A0C42  ; marks ServoOffset as valid after a reset
MAX_OFFSET          EQU 200         ; bigger than this = RAM garbage, ignore

; Player record layout (one per player, in RAM)
P_COUNT             EQU 0           ; # of taps recorded
P_PREV              EQU 4           ; last debounced state (1 = pressed)
P_LOCK              EQU 8           ; debounce countdown (ms)
P_TIMES             EQU 12          ; tap times in ms, N_NOTES words
P_SIZE              EQU (P_TIMES + 4*N_NOTES)
	
	
; *********************************************************************
; ************************* ROM CONSTANTS AREA ************************
; *********************************************************************
; Constants and code area starts at address 0x0000.0000
	AREA    MyConstants, DATA, READONLY, ALIGN=2		; Flash EEPROM

; Gap lengths (ms) the random rhythm is built from -- start of one beep to
; the start of the next. Must be exactly 4 values, each bigger than BEEP_MS.
IntervalChoices
	DCD	500, 750, 1000, 1500
			
		 
; *********************************************************************
; ************************* RAM VARIABLES AREA ************************
; *********************************************************************
; SRAM variables area starts at address 0x2000.0000
	AREA    MyVariables, DATA, READWRITE, ALIGN=2		; SRAM

Rhythm	SPACE	4*N_INTERVALS   ; this round's random gaps (ms)
Seed	SPACE	4               ; random number generator state
MainSP	SPACE	4               ; stack pointer at the top level (for restart)
ServoMagic	SPACE	4           ; = SERVO_MAGIC once ServoOffset is valid
ServoOffset	SPACE	4           ; net turn from home in 20 ms steps (+ = CW)
; NOTE: Startup.s does not clear RAM, so ServoMagic/ServoOffset survive the
;       reset button. That's what lets the servo find home after a reset.
Player1	SPACE	P_SIZE
Player2	SPACE	P_SIZE
Score1	SPACE	4               ; total error (ms) -- add to Watch window
Score2	SPACE	4
Winner	SPACE	4               ; 1 = Player 1, 2 = Player 2, 0 = tie

		  
; *********************************************************************
; *************************** CODE AREA IN ROM ************************
; *********************************************************************
	AREA    |.text|, CODE, READONLY, ALIGN=2		; Flash ROM
		    
		  
	EXPORT  Start
; Port Configuration Subroutine Labels
	IMPORT	portAconfig
	IMPORT	portBconfig
	IMPORT	portCconfig
	IMPORT	portDconfig
	IMPORT	portFconfig
; SysTick Timer Subroutine Labels
	IMPORT	SysTick_Config
	IMPORT	SysTick_Wait
	IMPORT	SysTick_Wait10ms
; Test Subroutine Labels
	IMPORT	specificAim1_LEDs
	IMPORT	specificAim2_buttons
	IMPORT	specificAim3_buzzer
	IMPORT	specificAim4_motor
; Helpers shared with the specific aims
	IMPORT	Buzzer_Tone             ; specificAim3_buzzer.s
	IMPORT	Servo_Hold              ; specificAim4_motor.s
			  





Start

; Configure Ports
	BL		portAconfig
	BL		portBconfig
	BL		portCconfig
	BL		portDconfig
	BL		portFconfig
	NOP
; Configure SysTick Timer
	BL		SysTick_Config
	NOP

;	Test Subroutines (each one loops forever -- uncomment ONE to test it)
;	BL		specificAim1_LEDs
;	BL		specificAim2_buttons
;	BL		specificAim3_buzzer
;	BL		specificAim4_motor
	NOP

; *********** START YOUR CODE FOR SPECIFIC AIM 5 HERE *****************

; ---- 0. Remember the top-level stack pointer so a restart from inside
;         any subroutine can throw away the nested calls ----
	MOV	R0, SP
	LDR	R1, =MainSP
	STR	R0, [R1]

; ---- 1. Turn the servo back home, then wait for SW1 (middle LED blinks) ----
	BL	ServoHome
	BL	WaitForStart

; ---- 2. Make a new random rhythm and play it on the buzzer ----
StartRound
	LDR	R1, =LEDS_ALL_ADDR      ; LEDs off
	MOV	R0, #0
	STR	R0, [R1]
	BL	ServoHome               ; undo last round's turn toward the winner
	BL	MakeRhythm
	MOV	R0, #500                ; short pause after the start press
	BL	Wait_ms
	BL	PlayRhythm

; ---- 3. "GO!" -- green LED on, both players tap the rhythm back ----
	LDR	R1, =LED_GO_ADDR
	MOV	R0, #LED_GO
	STR	R0, [R1]

	BL	RecordTaps

	LDR	R1, =LEDS_ALL_ADDR      ; round over: all LEDs off (green too)
	MOV	R0, #0
	STR	R0, [R1]

; ---- 4. Score each player (lower = closer to the original rhythm) ----
	LDR	R0, =Player1
	BL	ScorePlayer
	MOV	R4, R0                  ; R4 = Player 1 error
	LDR	R1, =Score1
	STR	R4, [R1]

	LDR	R0, =Player2
	BL	ScorePlayer
	MOV	R5, R0                  ; R5 = Player 2 error
	LDR	R1, =Score2
	STR	R5, [R1]

; ---- 5. Decide the winner ----
	CMP	R4, R5
	BLO	Player1Wins
	BHI	Player2Wins

	MOV	R6, #0                  ; tie: servo stays home, all LEDs blink
	MOV	R7, #LED_ALL
	MOV	R0, #0
	B	ShowWinner

Player1Wins
	MOV	R6, #1                  ; turn clockwise toward Player 1
	MOV	R7, #LED_P1
	MOV	R0, #1
	B	ShowWinner

Player2Wins
	MOV	R6, #-1                 ; turn counterclockwise toward Player 2
	MOV	R7, #LED_P2
	MOV	R0, #2

; ---- 6. Show the winner until reset ----
; R6 = servo direction (+1 CW / -1 CCW / 0 none), R7 = LED pattern
ShowWinner
	LDR	R1, =Winner
	STR	R0, [R1]

	LDR	R0, =WIN_TONE           ; victory beep
	MOV	R1, #400
	BL	Buzzer_Tone

	CMP	R6, #0                  ; turn the servo toward the winner
	BEQ	ShowWinner_Turned
	MOV	R4, #SPIN_FRAMES
ShowWinner_Turn
	MOV	R0, R6
	BL	ServoStep               ; one 20 ms step (also updates ServoOffset)
	SUBS	R4, R4, #1
	BNE	ShowWinner_Turn
ShowWinner_Turned

; One 20 ms servo frame per pass so SW1 is checked every 20 ms.
; LED(s) toggle every 32 frames (~0.64 s) using bit 5 of the frame count.
	MOV	R4, #0                  ; R4 = frame counter
ShowWinner_Loop
	MOV	R0, #0
	TST	R4, #0x20
	BNE	ShowWinner_LED
	MOV	R0, R7                  ; winner LED(s) on
ShowWinner_LED
	LDR	R1, =LEDS_ALL_ADDR
	STR	R0, [R1]

	LDR	R0, =SERVO_STOP         ; servo stays still, pointing at winner
	MOV	R1, #1
	BL	Servo_Hold
	ADD	R4, R4, #1

	LDR	R1, =SW1_ADDR           ; SW1 pressed -> play again
	LDR	R0, [R1]
	TST	R0, #SW1
	BNE	ShowWinner_Loop

	MOV	R0, R4
	BL	SeedFromPress
	B	StartRound

	LTORG                           ; literal pool (keeps LDR =constants in range)



; *********************************************************************
; ************************* AIM 5 SUBROUTINES *************************
; *********************************************************************

; ******************** CheckRestart ********************
; If SW1 is pressed, abandons the current round (does NOT return).
; Otherwise returns normally. Call it from loops during the round.
; Modifies: R0, R1
CheckRestart
	LDR	R1, =SW1_ADDR
	LDR	R0, [R1]
	TST	R0, #SW1
	BEQ	AbortRound              ; 0 = pressed
	BX	LR

; ******************** AbortRound ********************
; Jumped to (not called) when SW1 is pressed mid-round.
; Restores the top-level stack, turns the LEDs off, reseeds the random
; number generator from this press, and starts a brand-new round.
AbortRound
	LDR	R0, =MainSP             ; unwind all nested subroutine calls
	LDR	R0, [R0]
	MOV	SP, R0

	LDR	R1, =LEDS_ALL_ADDR      ; LEDs off
	MOV	R0, #0
	STR	R0, [R1]

	LDR	R0, =NVIC_ST_CURRENT_R  ; extra randomness: SysTick count
	LDR	R0, [R0]
	BL	SeedFromPress           ; waits for SW1 release
	B	StartRound

	LTORG                           ; literal pool (keeps LDR =constants in range)



; ******************** ServoStep ********************
; Turns the servo for one 20 ms step and records it in ServoOffset.
; Input:  R0 = +1 (clockwise) or -1 (counterclockwise)
; Output: none
; Modifies: R0-R3 (R4 saved)
ServoStep
	PUSH	{R4, LR}
	MOV	R4, R0                  ; R4 = direction
	LDR	R0, =SERVO_SPIN_CCW
	CMP	R4, #0
	BLT	ServoStep_Go
	LDR	R0, =SERVO_SPIN_CW
ServoStep_Go
	MOV	R1, #1                  ; one frame = 20 ms
	BL	Servo_Hold

	LDR	R1, =ServoOffset        ; ServoOffset += direction
	LDR	R0, [R1]
	ADD	R0, R0, R4
	STR	R0, [R1]
	POP	{R4, LR}
	BX	LR



; ******************** ServoHome ********************
; Turns the servo back until ServoOffset = 0 (home).
; If ServoMagic is wrong or ServoOffset is unreasonable (first power-up,
; RAM is random), it just calls the current spot home.
; Input: none   Output: none
; Modifies: R0-R3 (R4 saved)
ServoHome
	PUSH	{R4, LR}
	LDR	R1, =ServoMagic         ; is the saved offset trustworthy?
	LDR	R0, [R1]
	LDR	R2, =SERVO_MAGIC
	CMP	R0, R2
	BNE	ServoHome_Invalid

	LDR	R1, =ServoOffset
	LDR	R4, [R1]                ; R4 = offset (signed)
	LDR	R2, =MAX_OFFSET
	CMP	R4, R2
	BGT	ServoHome_Invalid
	RSB	R2, R2, #0              ; R2 = -MAX_OFFSET
	CMP	R4, R2
	BLT	ServoHome_Invalid

ServoHome_Loop
	CMP	R4, #0
	BEQ	ServoHome_Done          ; home!
	BGT	ServoHome_Back
	MOV	R0, #1                  ; offset < 0 -> turn clockwise
	B	ServoHome_Step
ServoHome_Back
	MOV	R0, #-1                 ; offset > 0 -> turn counterclockwise
ServoHome_Step
	BL	ServoStep
	LDR	R1, =ServoOffset
	LDR	R4, [R1]
	B	ServoHome_Loop

ServoHome_Invalid
	LDR	R1, =ServoMagic         ; start tracking from here
	LDR	R0, =SERVO_MAGIC
	STR	R0, [R1]
	LDR	R1, =ServoOffset
	MOV	R0, #0
	STR	R0, [R1]

ServoHome_Done
	LDR	R0, =SERVO_STOP         ; make sure it's stopped
	MOV	R1, #1
	BL	Servo_Hold
	POP	{R4, LR}
	BX	LR

	LTORG                           ; literal pool (keeps LDR =constants in range)



; ******************** WaitForStart ********************
; Keeps the servo stopped and blinks the middle LED until SW1 is pressed,
; then uses the press to seed the random number generator.
; Input: none   Output: none
; Modifies: R0-R3 (R4 saved)
WaitForStart
	PUSH	{R4, LR}
	MOV	R4, #0                  ; R4 = frame counter

WaitForStart_Loop
	MOV	R0, #0
	TST	R4, #0x20               ; toggle LED every 32 frames (~0.64 s)
	BEQ	WaitForStart_LED
	MOV	R0, #LED_MID
WaitForStart_LED
	LDR	R1, =LED_MID_ADDR
	STR	R0, [R1]

	LDR	R0, =SERVO_STOP         ; one 20 ms servo frame (stopped)
	MOV	R1, #1
	BL	Servo_Hold
	ADD	R4, R4, #1

	LDR	R1, =SW1_ADDR
	LDR	R0, [R1]
	TST	R0, #SW1
	BNE	WaitForStart_Loop       ; 1 = not pressed

	MOV	R0, R4
	BL	SeedFromPress

	POP	{R4, LR}
	BX	LR



; ******************** SeedFromPress ********************
; Call right after SW1 is seen pressed. Counts how long SW1 stays held
; with a very fast loop (a human can't hold it the same length twice),
; mixes that and R0 into Seed, then waits out the release bounce.
; Input:  R0 = any extra changing number (e.g. a frame counter)
; Output: none
; Modifies: R0-R3
SeedFromPress
	PUSH	{R4, LR}
	MOV	R4, R0                  ; R4 = extra entropy
	MOV	R2, #0                  ; R2 = hold counter
	LDR	R1, =SW1_ADDR
SeedFromPress_Held
	ADD	R2, R2, #1
	LDR	R0, [R1]
	TST	R0, #SW1
	BEQ	SeedFromPress_Held      ; still held (0 = pressed)

	LDR	R1, =Seed               ; Seed = Seed*31 + frames, then XOR hold count
	LDR	R0, [R1]
	MOV	R3, #31
	MUL	R0, R0, R3
	ADD	R0, R0, R4
	EOR	R0, R0, R2
	STR	R0, [R1]

	MOV	R0, #50                 ; let the button stop bouncing
	BL	Wait_ms
	POP	{R4, LR}
	BX	LR



; ******************** Random ********************
; Linear congruential generator: Seed = Seed x 1664525 + 1013904223
; Input: none   Output: R0 = new 32-bit random number
; Modifies: R0-R2
Random
	LDR	R1, =Seed
	LDR	R0, [R1]
	LDR	R2, =1664525
	MUL	R0, R0, R2
	LDR	R2, =1013904223
	ADD	R0, R0, R2
	STR	R0, [R1]
	BX	LR



; ******************** MakeRhythm ********************
; Fills Rhythm[] with N_INTERVALS random gaps picked from IntervalChoices.
; Tries again until the total is between RHYTHM_MIN_MS and RHYTHM_MAX_MS.
; Input: none   Output: Rhythm[] filled in
; Modifies: R0-R3 (R4-R7 saved)
MakeRhythm
	PUSH	{R4-R7, LR}
	LDR	R7, =IntervalChoices

MakeRhythm_Retry
	LDR	R4, =Rhythm             ; R4 -> Rhythm[0]
	MOV	R5, #N_INTERVALS        ; R5 = gaps left to pick
	MOV	R6, #0                  ; R6 = total length

MakeRhythm_Loop
	BL	Random
	LSR	R0, R0, #16             ; use upper bits (better randomness)
	AND	R0, R0, #3              ; 0..3
	LDR	R0, [R7, R0, LSL #2]    ; R0 = IntervalChoices[0..3]
	STR	R0, [R4], #4            ; Rhythm[i] = R0
	ADD	R6, R6, R0
	SUBS	R5, R5, #1
	BNE	MakeRhythm_Loop

	LDR	R0, =RHYTHM_MIN_MS      ; total in range?
	CMP	R6, R0
	BLO	MakeRhythm_Retry
	LDR	R0, =RHYTHM_MAX_MS
	CMP	R6, R0
	BHI	MakeRhythm_Retry

	POP	{R4-R7, LR}
	BX	LR

	LTORG                           ; literal pool (keeps LDR =constants in range)



; ******************** PlayRhythm ********************
; Plays N_NOTES beeps spaced by the intervals in the Rhythm table.
; The middle LED is on during each beep.
; Input: none   Output: none
; Modifies: R0-R3 (R4-R6 saved)
PlayRhythm
	PUSH	{R4-R6, LR}
	LDR	R4, =Rhythm             ; R4 -> next interval
	MOV	R5, #N_NOTES            ; R5 = beeps left
	LDR	R6, =LED_MID_ADDR

PlayRhythm_Loop
	MOV	R0, #LED_MID            ; beep with middle LED on
	STR	R0, [R6]
	BL	Beep
	MOV	R0, #0
	STR	R0, [R6]

	SUBS	R5, R5, #1
	BEQ	PlayRhythm_Done         ; that was the last beep

	LDR	R0, [R4], #4            ; R0 = interval, advance pointer
	SUB	R0, R0, #BEEP_MS        ; silence = interval - beep length
	BL	Wait_ms_Check           ; (SW1 restarts the round)
	B	PlayRhythm_Loop

PlayRhythm_Done
	POP	{R4-R6, LR}
	BX	LR



; ******************** Beep ********************
; Plays GAME_TONE for BEEP_MS, in 10 ms pieces so SW1 can still restart.
; Modifies: R0-R3 (R4 saved)
Beep
	PUSH	{R4, LR}
	MOV	R4, #(BEEP_MS/10)
Beep_Loop
	BL	CheckRestart
	LDR	R0, =GAME_TONE
	MOV	R1, #10
	BL	Buzzer_Tone
	SUBS	R4, R4, #1
	BNE	Beep_Loop
	POP	{R4, LR}
	BX	LR



; ******************** RecordTaps ********************
; Polls both buttons every 1 ms and records the time (ms since GO) of each
; player's taps. Player LEDs mirror their buttons.
; Ends when both players have N_NOTES taps, or nobody taps for
; START_TIMEOUT ms at the start, or IDLE_TIMEOUT ms after the last tap.
; Input: none   Output: Player1 / Player2 records filled in
; Modifies: R0-R3, R12 (R4-R7 saved)
RecordTaps
	PUSH	{R4-R7, LR}
	LDR	R0, =Player1
	BL	Player_Init
	LDR	R0, =Player2
	BL	Player_Init

	MOV	R4, #0                  ; R4 = time since GO (ms)
	MOV	R5, #0                  ; R5 = ms since last tap
	MOV	R6, #0                  ; R6 = 1 once anyone has tapped

RecordTaps_Loop
	BL	CheckRestart            ; SW1 restarts the round
	LDR	R0, =TICK_1MS           ; wait 1 ms
	BL	SysTick_Wait
	ADD	R4, R4, #1
	ADD	R5, R5, #1

	LDR	R1, =BUTTONS_ADDR
	LDR	R7, [R1]                ; R7 = PC5:PC4 (0 = pressed)

	; -- player LEDs follow their buttons --
	MOV	R0, #0
	TST	R7, #BTN_P1
	BNE	RecordTaps_LED2
	ORR	R0, R0, #LED_P1
RecordTaps_LED2
	TST	R7, #BTN_P2
	BNE	RecordTaps_LEDset
	ORR	R0, R0, #LED_P2
RecordTaps_LEDset
	LDR	R1, =LEDS_PLAYER_ADDR
	STR	R0, [R1]

	; -- Player 1 --
	MOV	R1, #0                  ; R1 = 1 if pressed
	TST	R7, #BTN_P1
	BNE	RecordTaps_P1
	MOV	R1, #1
RecordTaps_P1
	LDR	R0, =Player1
	MOV	R2, R4
	BL	Player_Update
	CMP	R0, #0
	BEQ	RecordTaps_Btn2
	MOV	R5, #0                  ; new tap: reset idle timer
	MOV	R6, #1

	; -- Player 2 --
RecordTaps_Btn2
	MOV	R1, #0
	TST	R7, #BTN_P2
	BNE	RecordTaps_P2
	MOV	R1, #1
RecordTaps_P2
	LDR	R0, =Player2
	MOV	R2, R4
	BL	Player_Update
	CMP	R0, #0
	BEQ	RecordTaps_CheckDone
	MOV	R5, #0
	MOV	R6, #1

	; -- both players finished? --
RecordTaps_CheckDone
	LDR	R0, =Player1
	LDR	R0, [R0, #P_COUNT]
	CMP	R0, #N_NOTES
	BLO	RecordTaps_CheckTime
	LDR	R0, =Player2
	LDR	R0, [R0, #P_COUNT]
	CMP	R0, #N_NOTES
	BHS	RecordTaps_Done

	; -- timeout? --
RecordTaps_CheckTime
	LDR	R0, =START_TIMEOUT
	CMP	R6, #0
	BEQ	RecordTaps_Compare
	LDR	R0, =IDLE_TIMEOUT
RecordTaps_Compare
	CMP	R5, R0
	BLO	RecordTaps_Loop

RecordTaps_Done
	POP	{R4-R7, LR}
	BX	LR

	LTORG                           ; literal pool (keeps LDR =constants in range)



; ******************** Player_Init ********************
; Input: R0 -> player record.  Clears count, state and debounce timer.
; Modifies: R1
Player_Init
	MOV	R1, #0
	STR	R1, [R0, #P_COUNT]
	STR	R1, [R0, #P_PREV]
	STR	R1, [R0, #P_LOCK]
	BX	LR



; ******************** Player_Update ********************
; Debounces one button and records the time of each new press.
; Input:  R0 -> player record
;         R1 = 1 if the button reads pressed right now, else 0
;         R2 = current time (ms)
; Output: R0 = 1 if a new tap was recorded, else 0
; Modifies: R0-R3, R12 (R4 saved)
Player_Update
	PUSH	{R4, LR}
	MOV	R4, R0                  ; R4 -> record
	MOV	R0, #0                  ; default: no new tap

	LDR	R3, [R4, #P_LOCK]       ; still in debounce window?
	CMP	R3, #0
	BEQ	Player_Update_Check
	SUB	R3, R3, #1
	STR	R3, [R4, #P_LOCK]
	B	Player_Update_Exit

Player_Update_Check
	LDR	R3, [R4, #P_PREV]
	CMP	R1, R3
	BEQ	Player_Update_Exit      ; no change
	STR	R1, [R4, #P_PREV]       ; state changed: save it and
	MOV	R3, #DEBOUNCE_MS        ; ignore bounces for a while
	STR	R3, [R4, #P_LOCK]
	CMP	R1, #0
	BEQ	Player_Update_Exit      ; it was a release, not a press

	LDR	R3, [R4, #P_COUNT]      ; new press!
	CMP	R3, #N_NOTES
	BHS	Player_Update_Exit      ; already have enough taps
	ADD	R12, R4, #P_TIMES
	STR	R2, [R12, R3, LSL #2]   ; times[count] = now
	ADD	R3, R3, #1
	STR	R3, [R4, #P_COUNT]
	MOV	R0, #1

Player_Update_Exit
	POP	{R4, LR}
	BX	LR



; ******************** ScorePlayer ********************
; error = sum over i of | (t[i] - t[i-1]) - Rhythm[i-1] |   (ms)
; Each interval the player never tapped adds MISS_PENALTY instead.
; Input:  R0 -> player record
; Output: R0 = total error in ms (lower is better)
; Modifies: R0-R3 (R4-R7 saved)
ScorePlayer
	PUSH	{R4-R7, LR}
	LDR	R5, [R0, #P_COUNT]      ; R5 = # taps
	ADD	R4, R0, #P_TIMES        ; R4 -> times[0]
	LDR	R6, =Rhythm             ; R6 -> original intervals
	MOV	R7, #0                  ; R7 = error total
	MOV	R3, #1                  ; R3 = i

ScorePlayer_Loop
	CMP	R3, #N_NOTES
	BHS	ScorePlayer_Done
	LDR	R1, [R6], #4            ; R1 = original interval
	CMP	R3, R5
	BHS	ScorePlayer_Missing     ; tap i never happened

	LDR	R0, [R4, R3, LSL #2]    ; t[i]
	SUB	R2, R3, #1
	LDR	R2, [R4, R2, LSL #2]    ; t[i-1]
	SUB	R0, R0, R2              ; player's interval
	SUBS	R0, R0, R1              ; minus original
	BPL	ScorePlayer_Add
	RSB	R0, R0, #0              ; absolute value
ScorePlayer_Add
	ADD	R7, R7, R0
	B	ScorePlayer_Next

ScorePlayer_Missing
	LDR	R0, =MISS_PENALTY
	ADD	R7, R7, R0

ScorePlayer_Next
	ADD	R3, R3, #1
	B	ScorePlayer_Loop

ScorePlayer_Done
	MOV	R0, R7
	POP	{R4-R7, LR}
	BX	LR

	LTORG                           ; literal pool (keeps LDR =constants in range)



; ******************** Wait_ms_Check ********************
; Same as Wait_ms, but SW1 restarts the round during the wait.
; Input: R0 = number of ms to wait.  Modifies: R0, R1, R3 (R4 saved)
Wait_ms_Check
	PUSH	{R4, LR}
	MOVS	R4, R0
	BEQ	Wait_ms_Check_Done
Wait_ms_Check_Loop
	BL	CheckRestart
	LDR	R0, =TICK_1MS
	BL	SysTick_Wait
	SUBS	R4, R4, #1
	BNE	Wait_ms_Check_Loop
Wait_ms_Check_Done
	POP	{R4, LR}
	BX	LR



; ******************** Wait_ms ********************
; Input: R0 = number of ms to wait.  Modifies: R0, R1, R3 (R4 saved)
Wait_ms
	PUSH	{R4, LR}
	MOVS	R4, R0
	BEQ	Wait_ms_Done
Wait_ms_Loop
	LDR	R0, =TICK_1MS
	BL	SysTick_Wait
	SUBS	R4, R4, #1
	BNE	Wait_ms_Loop
Wait_ms_Done
	POP	{R4, LR}
	BX	LR

      
    ALIGN      ; make sure the end of this section is aligned
    END        ; end of file
