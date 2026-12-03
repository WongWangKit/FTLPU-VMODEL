// Product transport: lpu transport wave arbiter.
`timescale 1ns/1ps
module lpu_transport_wave_arbiter #(
    parameter bit WAVE = 1'b0
) (
    input wire clk_i,
    input wire rst_ni,
    input wire native_req,
    input wire peer_req,
    input wire ip_busy,
    input wire bus_req,
    input wire bus_ready,
    input wire peer_hem,
    input wire mem_hem,
    input wire native_ret,
    output logic wave_live,
    output logic wave_peer,
    output logic wave_half,
    output logic rr_peer,
    output logic held,
    output logic held_peer,
    output logic pick
);

    assign pick=wave_live?wave_peer:(held && (held_peer?peer_req:native_req)?held_peer:
              (peer_req && (!native_req || rr_peer)));
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)begin wave_live<=0;wave_peer<=0;wave_half<=0;rr_peer<=0;held<=0;held_peer<=0;end
      else if(WAVE)begin
        if(wave_live)begin if(native_ret)wave_live<=0;end
        else if(!ip_busy && bus_req && bus_ready)begin
          wave_live<=1;wave_peer<=pick;wave_half<=pick?peer_hem:mem_hem;
          rr_peer<=!pick;held<=0;
        end else begin held<=!ip_busy && bus_req;held_peer<=pick;end
      end
endmodule
