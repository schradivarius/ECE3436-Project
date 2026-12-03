	THUMB


; ************ GPIO EQU directives *************	
; Port D is used for the passive buzzer on PD2.
; (PD0/PD1 are tied to PB6/PB7 on the LaunchPad and PD7 is a locked pin,
;  so PD2 is the cleanest choice.)

GPIO_PORTD_DATA_R   EQU 0x400073FC   ; GPIO Data register (all bits)
GPIO_PORTD_DIR_R    EQU 0x40007400   ; GPIO Direction register
GPIO_PORTD_AFSEL_R  EQU 0x40007420   ; GPIO Alternate Function Select
GPIO_PORTD_DR8R_R   EQU 0x40007508   ; GPIO 8-mA Drive Select
GPIO_PORTD_DEN_R    EQU 0x4000751C   ; GPIO Digital Enable
GPIO_PORTD_AMSEL_R  EQU 0x40007528   ; GPIO Analog Mode Select
GPIO_PORTD_PCTL_R   EQU 0x4000752C   ; GPIO Port Control
SYSCTL_RCGCGPIO_R   EQU 0x400FE608   ; GPIO Run Mode Clock Gating Control

BUZZER_PIN          EQU 0x04         ; PD2 = buzzer


; *********************************************************************
; *************************** CODE AREA IN ROM ************************
; *********************************************************************
	AREA    PortD_Config, CODE, READONLY, ALIGN=2		; Flash ROM
		  
		  

	EXPORT	portDconfig
		
		
		
		
portDconfig
	
; INITIALIZATION CODE ***********************************

; step 1:  activate clock for Port D
	LDR	R1, =SYSCTL_RCGCGPIO_R
	LDR	R0, [R1]
	ORR	R0, R0, #0x08           ; set bit 3 -> Port D clock on
	STR	R0, [R1]
	NOP
	NOP                             ; allow clock to settle

; step 2: unlock the lock register for Port D
	; PD2 is not a locked pin (only PD7 is on Port D), so no unlock needed.

; step 3: disable analog function on PD2
	LDR	R1, =GPIO_PORTD_AMSEL_R
	LDR	R0, [R1]
	BIC	R0, R0, #BUZZER_PIN
	STR	R0, [R1]
  
; step 4: clear PCTL bits for PD2 (bits 8-11) -> plain GPIO
	LDR	R1, =GPIO_PORTD_PCTL_R
	LDR	R0, [R1]
	BIC	R0, R0, #0x00000F00
	STR	R0, [R1]
 
; step 5: set direction register -> PD2 output
	LDR	R1, =GPIO_PORTD_DIR_R
	LDR	R0, [R1]
	ORR	R0, R0, #BUZZER_PIN
	STR	R0, [R1]

	; 8 mA drive on PD2 so the buzzer is louder (datasheet allows 2/4/8 mA)
	LDR	R1, =GPIO_PORTD_DR8R_R
	LDR	R0, [R1]
	ORR	R0, R0, #BUZZER_PIN
	STR	R0, [R1]
	
; step 6: clear PD2 in alternate function register
	LDR	R1, =GPIO_PORTD_AFSEL_R
	LDR	R0, [R1]
	BIC	R0, R0, #BUZZER_PIN
	STR	R0, [R1]
 
; step 7: enable digital function on PD2
	LDR	R1, =GPIO_PORTD_DEN_R
	LDR	R0, [R1]
	ORR	R0, R0, #BUZZER_PIN
	STR	R0, [R1]

; start with the buzzer pin low (silent)
	LDR	R1, =GPIO_PORTD_DATA_R
	LDR	R0, [R1]
	BIC	R0, R0, #BUZZER_PIN
	STR	R0, [R1]
	
	BX	LR
	
	
	ALIGN
		
	END
