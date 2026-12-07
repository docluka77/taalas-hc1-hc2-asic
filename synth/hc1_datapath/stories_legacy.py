"""Expose the seven asynchronous arrays of the frozen decoder for logic-only mapping.

The cuts have zero memory delay. Never add a synchronous macro area to this
result or interpret the cut timing as an implementable decoder frequency.
"""
import subprocess

REV='7e467001267344f9a601a717efe614d186a0b15f'


def source(repo):
    text=subprocess.check_output(['git','show',REV+':rtl_v3/taalas_stories260k_top.sv'],
                                 cwd=repo,text=True)
    ports=[]
    wires=[]
    def replace(a,b):
        nonlocal text
        if text.count(a)!=1:
            raise ValueError(a)
        text=text.replace(a,b)
    for i,(name,width,aw,index) in enumerate([
        ('weights',128,14,'weight_addr'),('scales',32,12,'scale_addr'),
        ('embedding',32,15,'{input_id,idx[5:0]}'),('gamma',32,10,'gamma_addr'),
        ('phase',64,11,'{pos_o,idx[1:0]}'),('sigmoid',17,11,'lut_index[10:0]'),
        ('cache',256,14,'read_addr')]):
        signed=' signed' if name in ('scales','embedding','gamma') else ''
        ports.extend([f'input wire{signed} [{width-1}:0] {name}_q',
                      f'output wire [{aw-1}:0] {name}_ra,{name}_wa',
                      f'output wire [{width-1}:0] {name}_wd',f'output wire {name}_we'])
        replace(f'{name}[{index}]',f'{name}_q')
        if name=='cache':
            wa,wd,we='write_addr','{value[128*grp+:128],key[128*grp+:128]}','state==STORE && rst_n'
        else:
            wa,wd=f'cfg_addr_i[{aw-1}:0]',f'cfg_data_i[{width-1}:0]'
            we=f'cfg_valid_i && cfg_ready_o && config_ok && cfg_space_i=={i}'
        wires.append(f'assign {name}_ra={index}, {name}_wa={wa}, {name}_wd={wd}, {name}_we={we};')
    replace('    input logic clk, rst_n,','    '+',\n    '.join(ports)+',\n    input logic clk, rst_n,')
    def cut(a,b,new=''):
        nonlocal text
        start=text.index(a)
        text=text[:start]+new+text[text.index(b,start):]
    cut('    logic [127:0] weights','    logic signed [31:0] x')
    cut('    always_ff @(posedge clk) if (cfg_valid_i','    function automatic logic signed [31:0] sat')
    cut('    always_ff @(posedge clk) if (state==STORE','    wire attention_valid;')
    return text.replace('endmodule','\n'.join(wires)+'\nendmodule')
