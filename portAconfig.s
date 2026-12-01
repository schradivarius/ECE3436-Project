	THUMB


; ************ GPIO EQU directives *************
; Port A is used for the servo motor signal on PA2.
; PA0/PA1 (UART0 to the debugger) are left untouched -- every write below
; is a read-modify-write that only changes the PA2 bit(s).

GPIO_PORTA_DATA_R   EQU 0x400043FC   ; GPIO Data register (all bits)
GPIO_PORTA_DIR_R    EQU 0x40004400   ; GPIO Direction register
GPIO_PORTA_AFSEL_R  EQU 0x40004420   ; GPIO Alternate Function Select
GPIO_PORTA_DEN_R    EQU 0x4000451C   ; GPIO Digital Enable
GPIO_PORTA_AMSEL_R  EQU 0x40004528   ; GPIO Analog Mode Select
GPIO_PORTA_PCTL_R   EQU 0x4000452C   ; GPIO Port Control
SYSCTL_RCGCGPIO_R   EQU 0x400FE608   ; GPIO Run Mode Clock Gating Control

SERVO_PIN           EQU 0x04         ; PA2 = servo signal (orange/yellow wire)


; *********************************************************************
; *************************** CODE AREA IN ROM ************************
; *********************************************************************
	AREA    PortA_Config, CODE, READONLY, ALIGN=2		; Flash ROM



	EXPORT	portAconfig




portAconfig

; INITIALIZATION CODE ***********************************

; step 1:  activate clock for Port A
	LDR	R1, =SYSCTL_RCGCGPIO_R
	LDR	R0, [R1]
	ORR	R0, R0, #0x01           ; set bit 0 -> Port A clock on
	STR	R0, [R1]
	NOP
	NOP                             ; allow clock to settle

; step 2: unlock the lock register for Port A
	; PA2 is not a locked pin (only PC0-3, PD7, PF0 are), so no unlock needed.

; step 3: disable analog function on PA2
	LDR	R1, =GPIO_PORTA_AMSEL_R
	LDR	R0, [R1]
	BIC	R0, R0, #SERVO_PIN
	STR	R0, [R1]

; step 4: clear PCTL bits for PA2 (bits 8-11) -> plain GPIO
	LDR	R1, =GPIO_PORTA_PCTL_R
	LDR	R0, [R1]
	BIC	R0, R0, #0x00000F00
	STR	R0, [R1]

; step 5: set direction register -> PA2 output
	LDR	R1, =GPIO_PORTA_DIR_R
	LDR	R0, [R1]
	ORR	R0, R0, #SERVO_PIN
	STR	R0, [R1]

; step 6: clear PA2 in alternate function register
	LDR	R1, =GPIO_PORTA_AFSEL_R
	LDR	R0, [R1]
	BIC	R0, R0, #SERVO_PIN
	STR	R0, [R1]

; step 7: enable digital function on PA2
	LDR	R1, =GPIO_PORTA_DEN_R
	LDR	R0, [R1]
	ORR	R0, R0, #SERVO_PIN
	STR	R0, [R1]

; start with the servo signal low
	LDR	R1, =GPIO_PORTA_DATA_R
	LDR	R0, [R1]
	BIC	R0, R0, #SERVO_PIN
	STR	R0, [R1]

	BX	LR


	ALIGN

	END
