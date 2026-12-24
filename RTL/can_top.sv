module can_top (
    input  logic       clock,
    input  logic       reset_n,

//  Physical Can Bus
    output logic       can_tx_pin,
    input  logic       can_rx_pin,
    
//  Host / Configuration Interface
    input  logic       enable,
    input  logic [5:0] config_prescaler,
    input  logic [3:0] config_prop_seg,
    input  logic [3:0] config_phase_seg1,
    input  logic [3:0] config_phase_seg2,
    input  logic [3:0] rjw,

//  Test Modes
    input  logic       loopback,
    input  logic       listen_only,

// ========================================================================
//  TX Interface
// ========================================================================

    input  logic        tx_request,
    input  logic [10:0] tx_identifier,
    input  logic        tx_rtr,
    input  logic [3:0]  tx_dlc,
    input  logic [63:0] tx_data,

    output logic        tx_active,
    output logic        tx_done,
    output logic        tx_success,
    output logic        tx_arbitration_lost,

// ========================================================================
//  RX Interface
// ========================================================================

    input  logic        rx_request,

    output logic [10:0] rx_identifier,
    output logic        rx_rtr,
    output logic [3:0]  rx_dlc,
    output logic [63:0] rx_data,
    output logic [14:0] rx_crc,
    output logic        rx_active,
    output logic        rx_done,
    output logic        rx_success,

// ========================================================================
// Error Status
// ========================================================================

    output logic        bus_idle,
    output logic        error_active,
    output logic        error_passive,
    output logic        bus_off,
    output logic [8:0]  tec,
    output logic [8:0]  rec,
    output logic        error_trigger,
    output logic        error_frame_active
);



// ========================================================================
// Internal Signals
// ========================================================================

logic can_tx_internal;
logic can_rx_internal;
logic can_rx_sync;

logic transmission_active;

logic sample_point;
logic bit_start;

logic sof_detected;


// Error handling internal signals
logic sending_error_flag;
logic error_tx;
// error_frame_active is now an output port
logic error_frame_done;

logic dominant_after_error_flag;
logic prolonged_error_flag;
logic dominant_during_passive_flag;
logic error_delimiter_form_error;

// Tx Errors
logic bit_error;
logic bit_error_during_flag;
logic tx_form_error;
logic tx_ack_error;
logic arbitration_stuff_error;

// Rx Errors
logic rx_form_error;
logic rx_crc_error;
logic rx_stuff_error;


// STATUS
logic [3:0] tx_state;
logic       stuff_bit_inserted;

logic       rx_ack_tx;
logic       rx_overload_trigger;

logic       raw_can_tx;
logic       can_bus_drive;
logic       tx_success_internal;
logic       rx_success_internal;
logic       raw_rx_active;
logic       raw_rx_done;
logic       raw_rx_success;
logic       local_tx_originating;
logic       suppress_local_rx_status;


// ========================================================================
// Physical Interface Mux (Loopback / Listen-Only)
// ========================================================================

    assign can_bus_drive   = can_tx_internal & rx_ack_tx;
    assign can_tx_pin      = (listen_only || bus_off) ? 1'b1 : can_bus_drive;
    
    assign can_rx_internal = loopback ? (bus_off ? 1'b1 : can_bus_drive) : can_rx_pin;

    always_ff @(posedge clock or negedge reset_n) begin
        if (!reset_n) begin
            local_tx_originating <= 1'b0;
        end
        else if (!enable || tx_arbitration_lost || (tx_done && !raw_rx_done)) begin
            local_tx_originating <= 1'b0;
        end
        else if (transmission_active && tx_state == 4'd1) begin
            local_tx_originating <= 1'b1;
        end
    end

    assign suppress_local_rx_status = !loopback && local_tx_originating;


// ========================================================================
// Bit Timing
// ========================================================================

    bit_timing u_bit_timing (
        .clock             (clock),
        .reset_n           (reset_n),
        .enable            (enable),
        .can_rx            (can_rx_internal),
        .prescaler         (config_prescaler),
        .prop_seg          (config_prop_seg),
        .phase_seg1        (config_phase_seg1),
        .phase_seg2        (config_phase_seg2),
        .rjw               (rjw),
        .tx_active         (transmission_active),
        .tx_dominant       (can_tx_internal == 1'b0),
        .can_rx_sync       (can_rx_sync),
        .sample_point      (sample_point),
        .bit_start         (bit_start),
        .bus_idle          (bus_idle),
        .sof_detected      (sof_detected)
    );


// ========================================================================
// Arbitration
// ======================================================================== 
    
    arbitration u_arbitration (
        .clock              (clock),
        .reset_n            (reset_n),
        .enable             (enable),
        .sample_point       (sample_point),
        .stuff_bit_inserted (stuff_bit_inserted),
        .id_enable          (tx_state == 4'd2),
        .rtr_enable         (tx_state == 4'd3),
        .can_tx             (can_tx_internal),
        .can_rx_sync        (can_rx_sync),
        .arbitration_lost   (tx_arbitration_lost),
        .arbitration_won    (),
        .lost_at_bit        ()
    );


// ========================================================================
// Error Handlers
// ========================================================================

    bit_error_detection u_bit_error (
        .clock                 (clock),
        .reset_n               (reset_n),
        .enable                (enable),
        .tx_bit                (can_tx_internal),
        .can_rx_sync           (can_rx_sync),
        .sample_point          (sample_point),
        .bit_start             (bit_start),
        .tx_active             (transmission_active || sending_error_flag),
        .current_state         (tx_state),
        .error_passive         (error_passive),
        .error_flag            (sending_error_flag),
        .bit_error             (bit_error),
        .bit_error_during_flag (bit_error_during_flag),
        .bit_error_state       ()
    );

    error_frame_generator u_error_frame (
        .clock                        (clock),
        .reset_n                      (reset_n),
        .enable                       (enable),
        .sample_point                 (sample_point),
        .bit_start                    (bit_start),
        .can_rx_sync                  (can_rx_sync),
        .error_trigger                (error_trigger),
        .overload_trigger             (rx_overload_trigger),
        .error_passive                (error_passive),
        .error_tx                     (error_tx),
        .error_frame_active           (error_frame_active),
        .sending_error_flag           (sending_error_flag),
        .error_frame_done             (error_frame_done),
        .dominant_after_error_flag    (dominant_after_error_flag),
        .prolonged_error_flag         (prolonged_error_flag),
        .dominant_during_passive_flag (dominant_during_passive_flag),
        .error_delimiter_form_error   (error_delimiter_form_error)
    );


        error_state_manager u_error_state (
        .clock                        (clock),
        .reset_n                      (reset_n),
        .enable                       (enable),
        .sample_point                 (sample_point),
        .can_rx_sync                  (can_rx_sync),
        .tx_active                    (transmission_active),
        .bit_error                    (bit_error),
        .stuff_error                  (rx_stuff_error),
        .crc_error                    (rx_crc_error),
        .form_error                   (tx_form_error | rx_form_error | error_delimiter_form_error),
        .ack_error                    (tx_ack_error),
        .dominant_during_passive_flag (dominant_during_passive_flag),
        .arbitration_stuff_error      (arbitration_stuff_error),
        .bit_error_during_flag        (bit_error_during_flag),
        .dominant_after_error_flag    (dominant_after_error_flag),
        .prolonged_error_flag         (prolonged_error_flag),
        .error_frame_done             (error_frame_done),
        .tx_success                   (tx_success_internal),
        .rx_success                   (rx_success_internal),
        .error_active                 (error_active),
        .error_passive                (error_passive),
        .bus_off                      (bus_off),
        .tec                          (tec),
        .rec                          (rec),
        .error_trigger                (error_trigger)
    );  

    
    // Mux between normal TX and Error Frame TX
    assign can_tx_internal = error_frame_active ? error_tx : raw_can_tx;

    // ========================================================================
    // TX Controller
    // ========================================================================
    can_tx u_tx (
        .clock                  (clock),
        .reset_n                (reset_n),
        .tx_request             (tx_request),
        .can_rx_sync            (can_rx_sync),
        .bus_idle               (bus_idle),
        .sample_point           (sample_point),
        .bit_start              (bit_start),
        .identifier             (tx_identifier),
        .rtr                    (tx_rtr),
        .dlc                    (tx_dlc),
        .data                   (tx_data),
        .bit_error              (bit_error),
        .error_passive          (error_passive),
        .error_frame_active     (error_frame_active),
        .error_frame_done       (error_frame_done),
        .arbitration_lost       (tx_arbitration_lost),
        .tx_bit                 (raw_can_tx),
        .tx_active              (transmission_active),
        .tx_done                (tx_done),
        .tx_success             (tx_success_internal),
        .stuffing_active        (),
        .ack_error              (tx_ack_error),
        .form_error             (tx_form_error),
        .arbitration_stuff_error(arbitration_stuff_error),
        .stuff_bit              (stuff_bit_inserted),
        .current_state          (tx_state)
    );
    
    assign tx_active  = transmission_active;
    assign tx_success = tx_success_internal;

    // ========================================================================
    // RX Controller
    // ========================================================================
    
    // Mask local ACK in listen-only mode and during this node's own normal-mode TX.
    // Loopback keeps self-ACK enabled as an intentional internal self-test mode.
    logic raw_rx_ack_tx;
    assign rx_ack_tx = (listen_only || (transmission_active && !loopback)) ? 1'b1 : raw_rx_ack_tx;
    
    can_rx u_rx (
        .clock                  (clock),
        .reset_n                (reset_n),
        .rx_request             (rx_request),
        .can_rx_sync            (can_rx_sync),
        .sof_detected           (sof_detected),
        .sample_point           (sample_point),
        .bit_start              (bit_start),
        .error_frame_done       (error_frame_done),
        .destuffing_active      (),
        .overload_active        (rx_overload_trigger),
        .rx_identifier          (rx_identifier),
        .rx_rtr                 (rx_rtr),
        .rx_dlc                 (rx_dlc),
        .rx_data                (rx_data),
        .rx_crc                 (rx_crc),
        .rx_active              (raw_rx_active),
        .rx_done                (raw_rx_done),
        .rx_success             (raw_rx_success),
        .ack_tx                 (raw_rx_ack_tx),
        .crc_error              (rx_crc_error),
        .form_error             (rx_form_error),
        .stuff_error            (rx_stuff_error),
        .current_state          ()
    );

    assign rx_active           = suppress_local_rx_status ? 1'b0 : raw_rx_active;
    assign rx_done             = suppress_local_rx_status ? 1'b0 : raw_rx_done;
    assign rx_success_internal = suppress_local_rx_status ? 1'b0 : raw_rx_success;
    assign rx_success          = rx_success_internal;

endmodule
