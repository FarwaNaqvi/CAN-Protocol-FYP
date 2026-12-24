// =============================================================================
// Tiva C TM4C123GH6PM - CAN 2.0A Communication
// Baud Rate: 500 kbps (matches FPGA CAN controller)
// CAN Pins: PE4 (RX), PE5 (TX) -- For Tiva C Custom Expansion Board
// =============================================================================

#include <stdint.h>
#include <stdbool.h>

#define PART_TM4C123GH6PM 1
#define TARGET_IS_TM4C123_RB1

#include "inc/hw_memmap.h"
#include "inc/hw_types.h"
#include "inc/hw_can.h"
#include "inc/hw_ints.h"
#include "inc/hw_gpio.h"
#include "driverlib/can.h"
#include "driverlib/gpio.h"
#include "driverlib/pin_map.h"
#include "driverlib/sysctl.h"
#include "driverlib/interrupt.h"
#include "driverlib/uart.h"
#include "utils/uartstdio.h"

// =============================================================================
// Required by Keil startup file
// =============================================================================
void SystemInit(void) {}

// =============================================================================
// Global Variables
// =============================================================================

volatile bool     g_bRXFlag   = false;
volatile bool     g_bTXFlag   = false;
volatile bool     g_bErrFlag  = false;
volatile uint32_t g_ui32ErrCounter = 0;

tCANMsgObject g_sTxMessage;
tCANMsgObject g_sRxMessage;

uint8_t g_ui8TxData[8];
uint8_t g_ui8RxData[8];

#define TX_MSG_OBJ  1
#define RX_MSG_OBJ  2

// =============================================================================
// CAN Interrupt Handler
// =============================================================================

volatile uint32_t g_ui32LastStatus = 0;

void CAN0IntHandler(void)
{
    uint32_t ui32Status;
    ui32Status = CANIntStatus(CAN0_BASE, CAN_INT_STS_CAUSE);

    if (ui32Status == CAN_INT_INTID_STATUS)
    {
        g_ui32LastStatus = CANStatusGet(CAN0_BASE, CAN_STS_CONTROL);
        g_bErrFlag = true;
        g_ui32ErrCounter++;
    }
    else if (ui32Status == TX_MSG_OBJ)
    {
        CANIntClear(CAN0_BASE, TX_MSG_OBJ);
        g_bTXFlag = true;
    }
    else if (ui32Status == RX_MSG_OBJ)
    {
        CANIntClear(CAN0_BASE, RX_MSG_OBJ);
        g_bRXFlag = true;
    }
    else
    {
        CANIntClear(CAN0_BASE, ui32Status);
    }
}

// =============================================================================
// LED Setup (PF1=Red, PF2=Blue, PF3=Green on LaunchPad)
// =============================================================================

void LED_Init(void)
{
    SysCtlPeripheralEnable(SYSCTL_PERIPH_GPIOF);
    while (!SysCtlPeripheralReady(SYSCTL_PERIPH_GPIOF)) {}
    GPIOPinTypeGPIOOutput(GPIO_PORTF_BASE, GPIO_PIN_1 | GPIO_PIN_2 | GPIO_PIN_3);
    // Turn on GREEN LED to show code is running
    GPIOPinWrite(GPIO_PORTF_BASE, GPIO_PIN_1 | GPIO_PIN_2 | GPIO_PIN_3, GPIO_PIN_3);
}

// =============================================================================
// Button Setup (PF4 = SW1 on LaunchPad, active-low)
// =============================================================================

void Button_Init(void)
{
    // PF4 is already enabled with GPIOF
    GPIOPinTypeGPIOInput(GPIO_PORTF_BASE, GPIO_PIN_4);
    GPIOPadConfigSet(GPIO_PORTF_BASE, GPIO_PIN_4,
                     GPIO_STRENGTH_2MA, GPIO_PIN_TYPE_STD_WPU);
}

bool Button_Pressed(void)
{
    static bool last_state = true;  // active-low, idle = high
    bool current = (GPIOPinRead(GPIO_PORTF_BASE, GPIO_PIN_4) & GPIO_PIN_4) ? true : false;
    if (last_state && !current)     // falling edge = press
    {
        last_state = current;
        SysCtlDelay(SysCtlClockGet() / 30);  // debounce
        return true;
    }
    last_state = current;
    return false;
}

// =============================================================================
// UART Setup (for debug printing to serial terminal)
// =============================================================================

void UART_Init(void)
{
    SysCtlPeripheralEnable(SYSCTL_PERIPH_GPIOA);
    while (!SysCtlPeripheralReady(SYSCTL_PERIPH_GPIOA)) {}

    SysCtlPeripheralEnable(SYSCTL_PERIPH_UART0);
    while (!SysCtlPeripheralReady(SYSCTL_PERIPH_UART0)) {}

    GPIOPinConfigure(GPIO_PA0_U0RX);
    GPIOPinConfigure(GPIO_PA1_U0TX);
    GPIOPinTypeUART(GPIO_PORTA_BASE, GPIO_PIN_0 | GPIO_PIN_1);

    UARTStdioConfig(0, 115200, SysCtlClockGet());
}

// =============================================================================
// CAN Initialization - 500 kbps on PE4/PE5
// =============================================================================

void CAN_Init(void)
{
    SysCtlPeripheralEnable(SYSCTL_PERIPH_GPIOE);
    while (!SysCtlPeripheralReady(SYSCTL_PERIPH_GPIOE)) {}

    SysCtlPeripheralEnable(SYSCTL_PERIPH_CAN0);
    while (!SysCtlPeripheralReady(SYSCTL_PERIPH_CAN0)) {}

    GPIOPinConfigure(GPIO_PE4_CAN0RX);
    GPIOPinConfigure(GPIO_PE5_CAN0TX);
    GPIOPinTypeCAN(GPIO_PORTE_BASE, GPIO_PIN_4 | GPIO_PIN_5);

    CANInit(CAN0_BASE);
    CANBitRateSet(CAN0_BASE, SysCtlClockGet(), 500000);

    CANIntEnable(CAN0_BASE, CAN_INT_MASTER | CAN_INT_ERROR | CAN_INT_STATUS);
    IntEnable(INT_CAN0);
    IntMasterEnable();

    CANEnable(CAN0_BASE);
}

// =============================================================================
// Setup RX Message Object (accept all IDs)
// =============================================================================

void CAN_SetupRX(void)
{
    g_sRxMessage.ui32MsgID     = 0;
    g_sRxMessage.ui32MsgIDMask = 0;
    g_sRxMessage.ui32Flags     = MSG_OBJ_RX_INT_ENABLE | MSG_OBJ_USE_ID_FILTER;
    g_sRxMessage.ui32MsgLen    = 8;
    g_sRxMessage.pui8MsgData   = g_ui8RxData;

    CANMessageSet(CAN0_BASE, RX_MSG_OBJ, &g_sRxMessage, MSG_OBJ_TYPE_RX);
}

// =============================================================================
// Send a CAN Frame
// =============================================================================

void CAN_Send(uint32_t ui32MsgID, uint8_t *pui8Data, uint8_t ui8Len)
{
    int i;
    g_sTxMessage.ui32MsgID     = ui32MsgID;
    g_sTxMessage.ui32MsgIDMask = 0;
    g_sTxMessage.ui32Flags     = MSG_OBJ_TX_INT_ENABLE;
    g_sTxMessage.ui32MsgLen    = ui8Len;
    g_sTxMessage.pui8MsgData   = pui8Data;

    CANMessageSet(CAN0_BASE, TX_MSG_OBJ, &g_sTxMessage, MSG_OBJ_TYPE_TX);

    UARTprintf("TX: ID=0x%03X DLC=%d Data=", ui32MsgID, ui8Len);
    for (i = 0; i < ui8Len; i++)
        UARTprintf("%02X ", pui8Data[i]);
    UARTprintf("\n");
}

// =============================================================================
// Print CAN error status in human-readable form
// =============================================================================

void CAN_PrintStatus(uint32_t status)
{
    if (status & CAN_STATUS_BUS_OFF)
        UARTprintf("  ** BUS-OFF **\n");
    if (status & CAN_STATUS_EWARN)
        UARTprintf("  ** ERROR WARNING (TEC or REC >= 96) **\n");
    if (status & CAN_STATUS_EPASS)
        UARTprintf("  ** ERROR PASSIVE (TEC or REC >= 128) **\n");
    if (status & CAN_STATUS_LEC_STUFF)
        UARTprintf("  Last Error: STUFF ERROR\n");
    if (status & CAN_STATUS_LEC_FORM)
        UARTprintf("  Last Error: FORM ERROR\n");
    if (status & CAN_STATUS_LEC_ACK)
        UARTprintf("  Last Error: ACK ERROR (no one ACKed our frame!)\n");
    if (status & CAN_STATUS_LEC_BIT1)
        UARTprintf("  Last Error: BIT1 ERROR (sent recessive, got dominant)\n");
    if (status & CAN_STATUS_LEC_BIT0)
        UARTprintf("  Last Error: BIT0 ERROR (sent dominant, got recessive)\n");
    if (status & CAN_STATUS_LEC_CRC)
        UARTprintf("  Last Error: CRC ERROR\n");
}

// =============================================================================
// Main
// =============================================================================

int main(void)
{
    uint32_t loop_count = 0;
    uint32_t rx_counter = 0;
    bool tx_sent = false;

    // Set system clock to 50 MHz
    SysCtlClockSet(SYSCTL_SYSDIV_4 | SYSCTL_USE_PLL |
                   SYSCTL_XTAL_16MHZ | SYSCTL_OSC_MAIN);

    LED_Init();
    SysCtlDelay(SysCtlClockGet() / 3);

    UART_Init();
    UARTprintf("\n\n");
    UARTprintf("========================================\n");
    UARTprintf("    Tiva C CAN 2.0A Debug Monitor\n");
    UARTprintf("========================================\n");
    UARTprintf("Clock : %d Hz\n", SysCtlClockGet());
    UARTprintf("Baud  : 500 kbps\n");
    UARTprintf("Pins  : PE4(RX) PE5(TX)\n");
    UARTprintf("========================================\n\n");

    GPIOPinWrite(GPIO_PORTF_BASE, GPIO_PIN_1 | GPIO_PIN_2 | GPIO_PIN_3, GPIO_PIN_2);

    CAN_Init();
    CAN_SetupRX();
    Button_Init();

    UARTprintf("CAN initialized. RX accepting ALL IDs.\n");
    UARTprintf("Sending 0x555 in 2 seconds...\n\n");

    // Prepare TX data
    g_ui8TxData[0] = 0xCA;
    g_ui8TxData[1] = 0xFE;
    g_ui8TxData[2] = 0xBE;
    g_ui8TxData[3] = 0xEF;
    g_ui8TxData[4] = 0xDE;
    g_ui8TxData[5] = 0xAD;
    g_ui8TxData[6] = 0x00;
    g_ui8TxData[7] = 0x01;

    // Wait 2 seconds so FPGA has time to initialize
    SysCtlDelay(SysCtlClockGet() * 2 / 3);

    // Send the frame
    UARTprintf("** Sending frame NOW **\n");
    CAN_Send(0x555, g_ui8TxData, 8);

    UARTprintf("Waiting for ACK and frames...\n\n");

    while (1)
    {
        int i;

        // ---- CHECK: Frame received ----
        if (g_bRXFlag)
        {
            rx_counter++;
            g_bRXFlag = false;
            g_sRxMessage.pui8MsgData = g_ui8RxData;
            CANMessageGet(CAN0_BASE, RX_MSG_OBJ, &g_sRxMessage, 0);

            UARTprintf("\n========================================\n");
            UARTprintf("--> FRAME RECEIVED #%d <--\n", rx_counter);
            UARTprintf("ID   : 0x%03X\n", g_sRxMessage.ui32MsgID & 0x7FF);
            UARTprintf("DLC  : %d bytes\n", g_sRxMessage.ui32MsgLen);
            UARTprintf("DATA : ");
            for (i = 0; i < g_sRxMessage.ui32MsgLen; i++)
            {
                UARTprintf("%02X ", g_ui8RxData[i]);
            }
            UARTprintf("\n========================================\n");

            // Toggle RED LED on every received frame
            GPIOPinWrite(GPIO_PORTF_BASE, GPIO_PIN_1,
                GPIOPinRead(GPIO_PORTF_BASE, GPIO_PIN_1) ^ GPIO_PIN_1);
        }

        // ---- CHECK: TX acknowledged ----
        if (g_bTXFlag)
        {
            g_bTXFlag = false;
            UARTprintf(">> TX confirmed by ACK! <<\n");
            // GREEN LED = success
            GPIOPinWrite(GPIO_PORTF_BASE, GPIO_PIN_1 | GPIO_PIN_2 | GPIO_PIN_3, GPIO_PIN_3);
        }

        // ---- CHECK: CAN Error ----
        if (g_bErrFlag)
        {
            g_bErrFlag = false;
            UARTprintf("!! CAN Error #%d  Status=0x%04X\n",
                       g_ui32ErrCounter, g_ui32LastStatus);
            CAN_PrintStatus(g_ui32LastStatus);

            // RED LED = error
            GPIOPinWrite(GPIO_PORTF_BASE, GPIO_PIN_1 | GPIO_PIN_2 | GPIO_PIN_3, GPIO_PIN_1);

            // Auto-recover from bus-off
            if (g_ui32LastStatus & CAN_STATUS_BUS_OFF)
            {
                UARTprintf("  Attempting bus-off recovery...\n");
                CANEnable(CAN0_BASE);
                CAN_SetupRX();
            }
        }

        // ---- PERIODIC STATUS (every ~2 seconds) ----
        loop_count++;
        if (loop_count >= 60)   // 60 * ~33ms delay = ~2s
        {
            uint32_t canStatus;
            loop_count = 0;
            canStatus = CANStatusGet(CAN0_BASE, CAN_STS_CONTROL);

            UARTprintf("[STATUS] Errs=%d  Status=0x%04X", g_ui32ErrCounter, canStatus);
            if (canStatus & CAN_STATUS_BUS_OFF)
                UARTprintf(" BUS-OFF!");
            else if (canStatus & CAN_STATUS_EPASS)
                UARTprintf(" ERR-PASSIVE");
            else if (canStatus & CAN_STATUS_EWARN)
                UARTprintf(" ERR-WARNING");
            else
                UARTprintf(" OK");
            UARTprintf("  RX=%d\n", rx_counter);
        }

        SysCtlDelay(SysCtlClockGet() / 30);  // ~33ms
    }
}

