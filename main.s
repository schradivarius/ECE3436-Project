;****************** main.s ***************
; Program written by: Group 20 -- Minh Pham, Abheek Satishkumar, Caleb Schrader
; Date Created: 11/10/2026
; Last Modified: 12/04/2026
; Brief description of the program:
;   Specific Aim 5 -- Two-Player Rhythm Duel.
;   After reset the middle LED blinks: press SW1 (on the LaunchPad) to start.
;   A random song snippet is picked (Mary Had a Little Lamb, Twinkle Twinkle
;   Little Star, or Jingle Bells -- never the same one twice in a row) and
;   played on the buzzer (~6 s, middle LED flashes with each note).
;   When the green GO LED (PB3) turns ON, both players tap the song's rhythm
;   back on their own button at the same time. Each player's LED lights
;   while their button is held. The time between consecutive taps is
;   compared to the song's timing; the smaller total error wins.
;   The servo turns toward the winner (Player 1 = RIGHT, Player 2 = LEFT)
;   and the winner's LED blinks (all LEDs blink + servo stays home on a tie).
;   SW1 at ANY time: servo goes home and a new round starts.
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
BUZZER_ADDR         EQU 0x40007010  ; PD2 only
SW1_ADDR            EQU 0x40025040  ; PF4 only (on-board SW1)
NVIC_ST_CURRENT_R   EQU 0xE000E018  ; SysTick current value (extra randomness)

LED_P1              EQU 0x01        ; PB0
LED_MID             EQU 0x02        ; PB1
LED_P2              EQU 0x04        ; PB2
LED_GO              EQU 0x08        ; PB3
LED_ALL             EQU 0x07        ; PB0-PB2 (used for a tie)
BTN_P1              EQU 0x10        ; PC4 (0 = pressed)
BTN_P2              EQU 0x20        ; PC5 (0 = pressed)
BUZZER_PIN          EQU 0x04        ; PD2
SW1                 EQU 0x10        ; PF4 (0 = pressed)

; Timing (16 MHz system clock)
TICK_1MS            EQU 16000       ; SysTick ticks in 1 ms

; Musical notes: half-period in SysTick ticks = 8,000,000 / frequency
N_C5                EQU 15289       ; 523 Hz
N_D5                EQU 13621       ; 587 Hz
N_E5                EQU 12135       ; 659 Hz
N_F5                EQU 11454       ; 698 Hz
N_G5                EQU 10204       ; 784 Hz
N_A5                EQU 9091        ; 880 Hz
N_C6                EQU 7645        ; 1047 Hz

; Song / game settings
NUM_SONGS           EQU 3           ; entries in SongTable
MAX_NOTES           EQU 16          ; longest song allowed (array size)
NOTE_GAP_MS         EQU 60          ; silence between notes (so repeats are heard)
LAST_NOTE_MS        EQU 600         ; how long the final note rings
DEBOUNCE_MS         EQU 30          ; ignore button for 30 ms after a change
START_TIMEOUT       EQU 10000       ; give up if nobody taps within 10 s
IDLE_TIMEOUT        EQU 3000        ; round ends 3 s after the last tap
MISS_PENALTY        EQU 2000        ; ms of error per missing tap interval

; Continuous-rotation servo (pulse width = speed/direction, not position)
SERVO_STOP          EQU 24000       ; 1.5 ms -> stopped
                                    ;  (if it creeps when it should be still,
                                    ;   nudge this up/down by ~100-300)
SERVO_TO_P1         EQU 28800       ; 1.8 ms -> turns RIGHT toward Player 1
SERVO_TO_P2         EQU 19200       ; 1.2 ms -> turns LEFT  toward Player 2
                                    ;  (turns the wrong way? swap these two)
SPIN_FRAMES         EQU 25          ; turn for 25 x 20 ms = 0.5 s toward winner
                                    ;  (raise/lower to turn more/less)
SERVO_MAGIC         EQU 0x5E7A0C43  ; marks ServoOffset as valid after a reset
MAX_OFFSET          EQU 200         ; bigger than this = RAM garbage, ignore

; Player record layout (one per player, in RAM)
P_COUNT             EQU 0           ; # of taps recorded
P_PREV              EQU 4           ; last debounced state (1 = pressed)
P_LOCK              EQU 8           ; debounce countdown (ms)
P_TIMES             EQU 12          ; tap times in ms, MAX_NOTES words
P_SIZE              EQU (P_TIMES + 4*MAX_NOTES)


; *********************************************************************
; ************************* ROM CONSTANTS AREA ************************
; *********************************************************************
; Constants and code area starts at address 0x0000.0000
	AREA    MyConstants, DATA, READONLY, ALIGN=2		; Flash EEPROM

; ---------------------------------------------------------------------
; Songs. Each one is:
;   DCD <number of notes>
;   DCD <note>, <ms until the NEXT note starts>   ... one pair per note
; The last note's time is 0. Every non-zero time must be > NOTE_GAP_MS,
; and a song can have at most MAX_NOTES notes.
; (quarter note = 400-450 ms, half = 2 quarters, etc.)
; ---------------------------------------------------------------------
SongTable
	DCD	Song_Mary, Song_Twinkle, Song_Jingle

; "Ma-ry had a lit-tle lamb, lit-tle lamb, lit-tle lamb"   (~6.2 s)
Song_Mary
	DCD	13
	DCD	N_E5,400, N_D5,400, N_C5,400, N_D5,400, N_E5,400, N_E5,400, N_E5,800
	DCD	N_D5,400, N_D5,400, N_D5,800
	DCD	N_E5,400, N_G5,400, N_G5,0

; "Twin-kle twin-kle lit-tle star, how I won-der what you are"   (~6.2 s)
Song_Twinkle
	DCD	14
	DCD	N_C5,400, N_C5,400, N_G5,400, N_G5,400, N_A5,400, N_A5,400, N_G5,800
	DCD	N_F5,400, N_F5,400, N_E5,400, N_E5,400, N_D5,400, N_D5,400, N_C5,0

; "Jin-gle bells, jin-gle bells, jin-gle all the way"   (~6.0 s)
Song_Jingle
	DCD	11
	DCD	N_E5,450, N_E5,450, N_E5,900
	DCD	N_E5,450, N_E5,450, N_E5,900
	DCD	N_E5,450, N_G5,450, N_C5,675, N_D5,225, N_E5,0


; *********************************************************************
; ************************* RAM VARIABLES AREA ************************
; *********************************************************************
; SRAM variables area starts at address 0x2000.0000
	AREA    MyVariables, DATA, READWRITE, ALIGN=2		; SRAM

Rhythm	SPACE	4*MAX_NOTES     ; this round's gaps between notes (ms)
NumNotes	SPACE	4           ; # of notes in this round's song
SongPtr	SPACE	4               ; -> first note pair of this round's song
SongNum	SPACE	4               ; 0 = Mary, 1 = Twinkle, 2 = Jingle Bells
Seed	SPACE	4               ; random number generator state
MainSP	SPACE	4               ; stack pointer at the top level (for restart)
ServoMagic	SPACE	4           ; = SERVO_MAGIC once ServoOffset is valid
ServoOffset	SPACE	4           ; net turn from home in 20 ms steps
                                ;  (+ = toward Player 1, - = toward Player 2)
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

; ---- 2. Every round starts here (SW1 always comes back here) ----
StartRound
	LDR	R1, =LEDS_ALL_ADDR      ; all LEDs off
	MOV	R0, #0
	STR	R0, [R1]
	BL	ServoHome               ; servo back to home position
	BL	PickSong                ; random song (not the same as last time)
	MOV	R0, #500                ; short pause after the SW1 press
	BL	Wait_ms_Check
	BL	PlaySong

; ---- 3. "GO!" -- green LED on, both players tap the rhythm back ----
	LDR	R1, =LED_GO_ADDR
	MOV	R0, #LED_GO
	STR	R0, [R1]

	BL	RecordTaps

	LDR	R1, =LEDS_ALL_ADDR      ; round over: all LEDs off (green too)
	MOV	R0, #0
	STR	R0, [R1]

; ---- 4. Score each player (lower = closer to the song's timing) ----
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
	MOV	R6, #1                  ; turn RIGHT toward Player 1
	MOV	R7, #LED_P1
	MOV	R0, #1
	B	ShowWinner

Player2Wins
	MOV	R6, #-1                 ; turn LEFT toward Player 2
	MOV	R7, #LED_P2
	MOV	R0, #2

; ---- 6. Show the winner until SW1 is pressed ----
; R6 = servo direction (+1 P1 / -1 P2 / 0 none), R7 = LED pattern
ShowWinner
	LDR	R1, =Winner
	STR	R0, [R1]

	BL	VictoryJingle

	CMP	R6, #0                  ; turn the servo toward the winner
	BEQ	ShowWinner_Turned
	MOV	R4, #SPIN_FRAMES
ShowWinner_Turn
	BL	CheckRestart            ; SW1 works even while it's turning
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

	BL	CheckRestart            ; SW1 -> servo home + new round
	B	ShowWinner_Loop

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
; Jumped to (not called) when SW1 is pressed during a round or on the
; winner screen. Restores the top-level stack, silences everything,
; reseeds the random number generator from this press, and starts a new
; round (StartRound turns the servo back home first).
AbortRound
	LDR	R0, =MainSP             ; unwind all nested subroutine calls
	LDR	R0, [R0]
	MOV	SP, R0

	LDR	R1, =LEDS_ALL_ADDR      ; LEDs off
	MOV	R0, #0
	STR	R0, [R1]
	LDR	R1, =BUZZER_ADDR        ; buzzer pin low
	STR	R0, [R1]

	LDR	R0, =NVIC_ST_CURRENT_R  ; extra randomness: SysTick count
	LDR	R0, [R0]
	BL	SeedFromPress           ; waits for SW1 release
	B	StartRound

	LTORG                           ; literal pool (keeps LDR =constants in range)



; ******************** ServoStep ********************
; Turns the servo for one 20 ms step and records it in ServoOffset.
; Input:  R0 = +1 (toward Player 1 / right) or -1 (toward Player 2 / left)
; Output: none
; Modifies: R0-R3 (R4 saved)
ServoStep
	PUSH	{R4, LR}
	MOV	R4, R0                  ; R4 = direction
	LDR	R0, =SERVO_TO_P2
	CMP	R4, #0
	BLT	ServoStep_Go
	LDR	R0, =SERVO_TO_P1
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
	MOV	R0, #1                  ; offset < 0 -> turn toward Player 1
	B	ServoHome_Step
ServoHome_Back
	MOV	R0, #-1                 ; offset > 0 -> turn toward Player 2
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

	LTORG                           ; literal pool (keeps LDR =constants in range)



; ******************** PickSong ********************
; Picks a random song from SongTable (never the same one twice in a row),
; then sets NumNotes, SongPtr, SongNum and copies its gaps into Rhythm[].
; Input: none   Output: the variables above
; Modifies: R0-R3 (R4-R6 saved)
PickSong
	PUSH	{R4-R6, LR}
PickSong_Retry
	BL	Random
	LSR	R0, R0, #16             ; use upper bits (better randomness)
	AND	R0, R0, #3              ; 0..3
	CMP	R0, #NUM_SONGS
	BHS	PickSong_Retry          ; 3 isn't a song, roll again
	LDR	R1, =SongNum
	LDR	R2, [R1]
	CMP	R0, R2
	BEQ	PickSong_Retry          ; same song as last round, roll again
	STR	R0, [R1]

	LDR	R1, =SongTable
	LDR	R4, [R1, R0, LSL #2]    ; R4 -> song
	LDR	R5, [R4], #4            ; R5 = # notes, R4 -> first note pair
	LDR	R1, =NumNotes
	STR	R5, [R1]
	LDR	R1, =SongPtr
	STR	R4, [R1]

	LDR	R6, =Rhythm             ; copy the N-1 gaps into Rhythm[]
	SUB	R5, R5, #1
PickSong_Copy
	CMP	R5, #0
	BEQ	PickSong_Done
	LDR	R0, [R4, #4]            ; time from this note to the next
	STR	R0, [R6], #4
	ADD	R4, R4, #8              ; next note pair
	SUB	R5, R5, #1
	B	PickSong_Copy

PickSong_Done
	POP	{R4-R6, LR}
	BX	LR



; ******************** PlaySong ********************
; Plays this round's song. Each note sounds for (gap - NOTE_GAP_MS), then
; NOTE_GAP_MS of silence, so the next note starts exactly 'gap' ms later.
; The middle LED is on while each note sounds. SW1 restarts at any time.
; Input: none   Output: none
; Modifies: R0-R3 (R4-R7 saved)
PlaySong
	PUSH	{R4-R7, LR}
	LDR	R4, =SongPtr
	LDR	R4, [R4]                ; R4 -> current note pair
	LDR	R5, =NumNotes
	LDR	R5, [R5]                ; R5 = notes left
	LDR	R6, =LED_MID_ADDR

PlaySong_Loop
	LDR	R7, [R4, #4]            ; R7 = ms until next note (0 = last note)
	MOV	R0, #LED_MID
	STR	R0, [R6]

	LDR	R0, [R4]                ; R0 = note (half-period)
	LDR	R1, =LAST_NOTE_MS
	CMP	R7, #0
	BEQ	PlaySong_Note
	SUB	R1, R7, #NOTE_GAP_MS    ; R1 = how long the note sounds
PlaySong_Note
	BL	PlayNote

	MOV	R0, #0                  ; LED off
	STR	R0, [R6]
	SUBS	R5, R5, #1
	BEQ	PlaySong_Done           ; that was the last note

	MOV	R0, #NOTE_GAP_MS        ; short silence before the next note
	BL	Wait_ms_Check
	ADD	R4, R4, #8              ; next note pair
	B	PlaySong_Loop

PlaySong_Done
	POP	{R4-R7, LR}
	BX	LR



; ******************** PlayNote ********************
; Square wave on the buzzer. Checks SW1 every half-period so a restart is
; instant. Total time is accurate to within one half-period.
; Input:  R0 = half-period in SysTick ticks (e.g. N_E5)
;         R1 = duration in ms
; Output: none
; Modifies: R0-R3 (R4-R7 saved)
PlayNote
	PUSH	{R4-R7, LR}
	MOV	R4, R0                  ; R4 = half-period (ticks)
	LDR	R2, =TICK_1MS
	MUL	R5, R1, R2              ; R5 = duration in ticks
	UDIV	R5, R5, R4              ; R5 = number of half-periods
	LDR	R6, =BUZZER_ADDR
	MOV	R7, #BUZZER_PIN         ; R7 = level to write next
	CMP	R5, #0
	BEQ	PlayNote_Done

PlayNote_Loop
	STR	R7, [R6]                ; write pin, then flip for next time
	EOR	R7, R7, #BUZZER_PIN
	MOV	R0, R4
	BL	SysTick_Wait
	BL	CheckRestart
	SUBS	R5, R5, #1
	BNE	PlayNote_Loop

PlayNote_Done
	MOV	R0, #0                  ; leave the buzzer pin low
	STR	R0, [R6]
	POP	{R4-R7, LR}
	BX	LR



; ******************** VictoryJingle ********************
; Quick C-E-G-C arpeggio when the winner is announced.
; Modifies: R0-R3
VictoryJingle
	PUSH	{R4, LR}
	LDR	R0, =N_C5
	MOV	R1, #120
	BL	PlayNote
	LDR	R0, =N_E5
	MOV	R1, #120
	BL	PlayNote
	LDR	R0, =N_G5
	MOV	R1, #120
	BL	PlayNote
	LDR	R0, =N_C6
	MOV	R1, #300
	BL	PlayNote
	POP	{R4, LR}
	BX	LR

	LTORG                           ; literal pool (keeps LDR =constants in range)



; ******************** RecordTaps ********************
; Polls both buttons every 1 ms and records the time (ms since GO) of each
; player's taps. Player LEDs mirror their buttons.
; Ends when both players have NumNotes taps, or nobody taps for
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
	LDR	R2, =NumNotes
	LDR	R2, [R2]                ; R2 = taps needed
	LDR	R0, =Player1
	LDR	R0, [R0, #P_COUNT]
	CMP	R0, R2
	BLO	RecordTaps_CheckTime
	LDR	R0, =Player2
	LDR	R0, [R0, #P_COUNT]
	CMP	R0, R2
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
	LDR	R12, =NumNotes
	LDR	R12, [R12]
	CMP	R3, R12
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
; Modifies: R0-R3 (R4-R8 saved)
ScorePlayer
	PUSH	{R4-R8, LR}
	LDR	R5, [R0, #P_COUNT]      ; R5 = # taps
	ADD	R4, R0, #P_TIMES        ; R4 -> times[0]
	LDR	R6, =Rhythm             ; R6 -> song's gaps
	MOV	R7, #0                  ; R7 = error total
	LDR	R8, =NumNotes
	LDR	R8, [R8]                ; R8 = # notes in the song
	MOV	R3, #1                  ; R3 = i

ScorePlayer_Loop
	CMP	R3, R8
	BHS	ScorePlayer_Done
	LDR	R1, [R6], #4            ; R1 = song's gap
	CMP	R3, R5
	BHS	ScorePlayer_Missing     ; tap i never happened

	LDR	R0, [R4, R3, LSL #2]    ; t[i]
	SUB	R2, R3, #1
	LDR	R2, [R4, R2, LSL #2]    ; t[i-1]
	SUB	R0, R0, R2              ; player's gap
	SUBS	R0, R0, R1              ; minus song's gap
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
	POP	{R4-R8, LR}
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

	LTORG                           ; literal pool (keeps LDR =constants in range)


    ALIGN      ; make sure the end of this section is aligned
    END        ; end of file
