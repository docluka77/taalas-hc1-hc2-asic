// Local layer assignment experiment on global-route segments. Keep this
// checkpoint separate from DRT. GCell counts are not design rule checks.
#include <algorithm>
#include <array>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
using namespace std;
constexpr int G=6300, N=1430;
using Grid=array<array<int,N>,N>;
Grid d2,d4,window;
struct Edge {int x,y,X,Y;string a,b;};
struct Counts {long long moved=0,steps=0,demand=0;};
Counts stats[8101];
void check(bool ok) {if(!ok) throw runtime_error("invalid route or window");}
bool vertical(const Edge &e,const char* layer) {return e.a==layer && e.b==layer && e.x==e.X && e.y!=e.Y;}
bool touches(const Edge &e,int x,int lo,int hi) {
    return min(e.x,e.X)<=x && x<=max(e.x,e.X) && min(e.y,e.Y)<=hi && max(e.y,e.Y)>=lo;
}
// Equal pitch, unweighted GCell edges. These thresholds describe demand,
// including all crossings in the selected windows, not capacity overflow.
void profile(const char* label) {
    long long sums[2]={},hot[2]={},excess[2]={},both=0;
    int peak[2]={};
    for(int i=0;i<N;i++) for(int j=0;j<N;j++) if(window[i][j]) {
        int d[]={d2[i][j],d4[i][j]};
        both+=d[0]>=8 || d[1]>=8;
        for(int l=0;l<2;l++) {
            sums[l]+=d[l];
            hot[l]+=d[l]>=8;
            excess[l]+=max(0,d[l]-7);
            peak[l]=max(peak[l],d[l]);
        }
    }
    for(int l=0;l<2;l++)
        cerr<<label<<" Metal"<<2+2*l<<" sum "<<sums[l]<<" ge8 "<<hot[l]
            <<" excess7 "<<excess[l]<<" peak "<<peak[l]<<" union "<<both<<"\n";
}
int main(int argc,char **argv) {
    check(argc==4);
    ifstream win(argv[1]);
    int x,y,k=0;
    while(win>>x>>y) {
        check(++k<=8100 && x>=0 && y>=0 && x+16<N && y+16<N);
        for(int i=x;i<x+16;i++) for(int j=y;j<y+16;j++) window[i][j]=k;
    }
    check(k>0);
    ofstream out(argv[3]);
    long long nets=0,via=0,len=0;
    for(int pass=0;pass<2;pass++) {
        ifstream input(argv[2]);
        check(input.good() && out.good());
        string net,sep;
        vector<Edge> edges;
        while(input>>net) {
            check(bool(input>>sep) && sep=="(");
            edges.clear();
            while(true) {
                input>>ws;
                if(input.peek()==')'){input.get();break;}
                Edge e;
                check(bool(input>>e.x>>e.y>>e.a>>e.X>>e.Y>>e.b));
                check(min({e.x,e.X,e.y,e.Y})>=0 && max({e.x,e.X,e.y,e.Y})<9000000);
                if(!pass) {
                    len+=abs(e.X-e.x)+abs(e.Y-e.y);
                    via+=e.a!=e.b;
                    if(vertical(e,"Metal2") || vertical(e,"Metal4")) {
                        auto &d=e.a=="Metal2"?d2:d4;
                        for(int j=min(e.y,e.Y)/G;j<max(e.y,e.Y)/G;j++) d[e.x/G][j]++;
                    }
                } else edges.push_back(e);
            }
            if(!pass) continue;
            ++nets;
            for(auto &e:edges) {
                if(!vertical(e,"Metal2")) continue;
                const int i=e.x/G,lo=min(e.y,e.Y),hi=max(e.y,e.Y),w=window[i][lo/G];
                if(!w || window[i][hi/G]!=w || hi-lo<2*G || edges.size()>96) continue;
                // Only degree-two internal bends bounded by two M2/M3 vias.
                // Reject all taps, lower pin connections and M4 intersections.
                Edge *l=nullptr,*r=nullptr;
                bool ok=true;
                for(auto &f:edges) if(&f!=&e && touches(f,e.x,lo,hi)) {
                    if(f.a=="Metal4" || f.b=="Metal4") {ok=false;break;}
                    if(f.a!="Metal2" && f.b!="Metal2") continue;
                    if(f.x!=f.X || f.y!=f.Y || (f.y!=lo && f.y!=hi) ||
                       (f.a!="Metal3" && f.b!="Metal3")) {ok=false;break;}
                    auto &p=f.y==lo?l:r;
                    if(p) {ok=false;break;}
                    p=&f;
                }
                if(!ok || !l || !r) continue;
                for(int j=lo/G;j<hi/G;j++)
                    if(d2[i][j]<8 || d4[i][j]>=8 || d2[i][j]<=d4[i][j]+1) ok=false;
                if(!ok) continue;
                for(int j=lo/G;j<hi/G;j++) {--d2[i][j];++d4[i][j];}
                for(auto f:{l,r}) {
                    if(f->a=="Metal2") f->a="Metal4";else f->b="Metal4";
                }
                e.a=e.b="Metal4";
                stats[w].steps+=(hi-lo)/G;
                ++stats[w].moved;
            }
            out<<net<<"\n(\n";
            for(auto &e:edges) out<<e.x<<" "<<e.y<<" "<<e.a<<" "<<e.X<<" "<<e.Y<<" "<<e.b<<"\n";
            out<<")\n";
        }
        check(input.eof());
        profile(pass?"after":"before");
    }
    out.close();check(out.good());
    for(int i=0;i<N;i++) for(int j=0;j<N;j++) stats[window[i][j]].demand+=d2[i][j];
    cout<<"nets "<<nets<<" dbu "<<len<<" via_steps "<<via<<"\n";
    for(int i=1;i<=k;i++) cout<<i<<" "<<stats[i].moved<<" "<<stats[i].steps<<" "<<stats[i].demand<<"\n";
}
