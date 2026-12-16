module flash_coupon(input src,output nearby,output a,output b,output c);
wire net58678;
sg13g2_buf_16 wire58678(.A(src),.X(net58678));
sg13g2_buf_16 _1286566_(.A(net58678),.X(nearby));
sg13g2_a22oi_1 _1326742_(.B1(net58678),.Y(a));
sg13g2_a22oi_1 _1326869_(.A2(net58678),.Y(b));
sg13g2_a22oi_1 _1327120_(.A2(net58678),.Y(c));
endmodule
