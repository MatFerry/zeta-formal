// Exhaust every operand pair, signedness and legal drop count at a small width.
module tb_mul_prefix;
  logic [5:0] x;
  logic [4:0] y;
  logic [10:0] p;
  logic [7:0] da, db;
  wire [3:0] ok, reject, fits;
  for (genvar n = 0; n < 4; n++) begin : cases
    mul_prefix #(.WA(6),.WB(5),.K(3),.SA(n>=2),.SB(n%2==1)) candidate(
        x,y,p,da,db,fits[n],ok[n]);
    mul_prefix #(.WA(6),.WB(5),.K(3),.SA(n>=2),.SB(n%2==1)) negative(
        x,y,(x==0 || y==0) ? 11'd1 : 11'd0,da,db,,reject[n]);
  end
  integer i,j,m,va,vb,a,b,count;
  initial begin
    count=0;
    for (m=0; m<4; m=m+1)
      for (i=0; i<64; i=i+1)
        for (j=0; j<32; j=j+1) begin
          x=i[5:0]; y=j[4:0];
          va = (m>=2 && i>=32) ? i-64 : i;
          vb = (m%2==1 && j>=16) ? j-32 : j;
          p = va*vb;
          for (a=0; a<=3; a=a+1)
            for (b=0; b<=2; b=b+1) begin
              da=a[7:0]; db=b[7:0];
              #1;
              if (fits[m] !== (((va<0 ? -va : va) < (8<<a)) && ((vb<0 ? -vb : vb) < (8<<b))))
                $fatal(1,"bad range detection");
              if (fits[m]) begin
                count=count+1;
                if (ok[m] !== 1'b1 || reject[m] !== 1'b0)
                  $fatal(1,"bad bound mode=%0d x=%0d y=%0d",m,va,vb);
              end
            end
        end
    $display("PASS K=3, 98304 signedness/operand/slice cases, %0d in range with bad outputs rejected",count);
    $finish;
  end
endmodule
