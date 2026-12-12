// SG13 Stories260K, 9 mm die, DBU = 1 nm, bin = 16 GCells.
#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
using namespace std;
constexpr int W=9000000, P=100800, N=(W+P-1)/P;
struct Bin { long long cell=0,macro=0,m2=0,m3=0,via=0; };
Bin bins[N][N];
void require(bool ok) { if(!ok) throw runtime_error("invalid geometry, input or layer"); }
int main(int argc,char **argv) {
    require(argc==3);
    ifstream inst(argv[1]),route(argv[2]);
    require(inst.good() && route.good());
    int x,y,X,Y,block;
    long long cells=0,macros=0,nets=0,wire=0;
    string name,master;
    while(inst>>name) {
        require(bool(inst>>master>>x>>y>>X>>Y>>block));
        require(0<=x && x<X && X<=W && 0<=y && y<Y && Y<=W && (block==0 || block==1));
        block ? ++macros : ++cells;
        for(int i=x/P;i<=(X-1)/P;++i) for(int j=y/P;j<=(Y-1)/P;++j) {
            auto &b=bins[i][j];
            (block ? b.macro : b.cell)+=1LL*(min(X,(i+1)*P)-max(x,i*P))*(min(Y,(j+1)*P)-max(y,j*P));
        }
    }
    string line,a,b;
    while(route>>name) {
        require(bool(route>>line) && line=="(");
        ++nets;
        while(true) {
            route>>ws;
            if(route.peek()==')') { route.get();break; }
            require(bool(route>>x>>y>>a>>X>>Y>>b));
            if(X<x) swap(x,X);
            if(Y<y) swap(y,Y);
            require(x>=0 && y>=0 && X<W && Y<W && (x==X || y==Y));
            if(a!=b) {
                require(x==X && y==Y);
                if(a=="Metal2" || b=="Metal2") ++bins[x/P][y/P].via;
                continue;
            }
            wire+=X-x+Y-y;
            if(a!="Metal2" && a!="Metal3") continue;
            while(x<X || y<Y) {
                auto &bin=bins[x/P][y/P];
                int dx=min(X,(x/P+1)*P)-x,dy=min(Y,(y/P+1)*P)-y;
                (a=="Metal2"?bin.m2:bin.m3)+=dx+dy;
                x+=dx;y+=dy;
            }
        }
    }
    require(inst.eof() && route.eof() && nets>0 && cells>0);
    cout<<cells<<" "<<macros<<" "<<nets<<" "<<wire<<"\n";
    for(int i=0;i<N;++i) for(int j=0;j<N;++j) {
        auto &b=bins[i][j];
        cout<<i*P<<" "<<j*P<<" "<<b.cell<<" "<<b.macro<<" "<<b.m2<<" "<<b.m3<<" "<<b.via<<"\n";
    }
}
