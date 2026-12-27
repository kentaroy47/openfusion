(* techmap_celltype = "$lcu" *)
module _80_lcu_kogge_stone (P, G, CI, CO);
	parameter WIDTH = 2;
	(* force_downto *) input [WIDTH-1:0] P, G;
	input CI;
	(* force_downto *) output [WIDTH-1:0] CO;
	wire _TECHMAP_FAIL_ = (WIDTH < 8);
	integer i, j;
	(* force_downto *) reg [WIDTH-1:0] p, g, pn, gn;
	wire [1023:0] _TECHMAP_DO_ = "proc; opt -fast";
	always @* begin
		p = P;
		g = G;
		g[0] = g[0] | (p[0] & CI);
		for (i = 0; (1 << i) < WIDTH; i = i + 1) begin
			pn = p;
			gn = g;
			for (j = (1 << i); j < WIDTH; j = j + 1) begin
				gn[j] = g[j] | (p[j] & g[j - (1 << i)]);
				pn[j] = p[j] & p[j - (1 << i)];
			end
			p = pn;
			g = gn;
		end
	end
	assign CO = g;
endmodule
