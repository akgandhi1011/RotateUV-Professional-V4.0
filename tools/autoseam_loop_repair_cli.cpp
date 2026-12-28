// Standalone audit and test executable. Production integration should call
// repairFromOBJ from existing src/autoseam_worker.cpp BEFORE emitting SEAM lines.
// This CLI does not need 3ds Max and does not replace the installed worker.
#include "../src/rounded_box_loop_repair.h"
#include <cstdlib>
#include <iostream>
using namespace akg_autoseam;

struct ParsedSeams {
    std::set<Edge> seams;
    std::vector<std::string> metadata;
};
static bool readSeams(std::string const& path,ParsedSeams& out) {
    std::ifstream in(path); if(!in)return false;
    std::string line;
    while(std::getline(in,line)) {
        std::istringstream words(line);std::string op;words>>op;
        if(op=="SEAM") {
            int a=0,b=0;
            if(!(words>>a>>b)||a<1||b<1||a==b)return false;
            out.seams.insert(Edge(a,b));
        } else if(op=="SEAMS"||op=="SEAM_COUNT") {
            // Regenerated below if present; avoid stale count lines.
        } else if(!line.empty()) out.metadata.push_back(line);
    }
    return true;
}
static bool writeSeams(std::string const& path,ParsedSeams const& raw,
                       std::set<Edge> const& fixed) {
    std::ofstream out(path);if(!out)return false;
    for(auto const& m:raw.metadata)out<<m<<'\n';
    for(Edge e:fixed)out<<"SEAM "<<e.a<<' '<<e.b<<'\n';
    return static_cast<bool>(out);
}
static bool seamsFromUV(std::string const& path,std::set<Edge>& out) {
    std::ifstream f(path);if(!f)return false;
    std::vector<std::vector<int>> fv,ft;
    std::string line;int nv=0;
    while(std::getline(f,line)) {
        std::istringstream s(line);std::string op;s>>op;
        if(op=="v")++nv;
        if(op=="f") {
            std::vector<int> v,t;
            std::string token;
            while(s>>token) {
                auto slash=token.find('/');
                if(slash==std::string::npos)return false;
                int a=parseIndex(token,nv);
                std::string str=token.substr(slash+1);
                std::size_t b=str.find('/');if(b!=std::string::npos)str=str.substr(0,b);
                int tv=0;try{tv=std::stoi(str);}catch(...){return false;}
                if(a<1||tv<1)return false;
                v.push_back(a);t.push_back(tv);
            }
            fv.push_back(v);ft.push_back(t);
        }
    }
    std::unordered_map<Edge,std::vector<Edge>,EdgeHash> byGeom;
    for(std::size_t i=0;i<fv.size();++i) {
        for(std::size_t k=0;k<fv[i].size();++k) {
            int a=fv[i][k],b=fv[i][(k+1)%fv[i].size()];
            Edge geom(a,b);int ta=ft[i][k],tb=ft[i][(k+1)%ft[i].size()];
            Edge tex(ta,tb);byGeom[geom].push_back(tex);
        }
    }
    for(auto const& e:byGeom) {
        if(e.second.size()==2 && !(e.second[0]==e.second[1]))out.insert(e.first);
    }
    return !out.empty();
}
static void usage() {
    std::cerr<<"Usage: autoseam_loop_repair_cli <mesh.obj> <input.seams> <output.seams>\n"
             <<"       autoseam_loop_repair_cli --from-vt <mesh-with-vt.obj> <output.seams>\n"
             <<"       autoseam_loop_repair_cli --inplace <mesh.obj> <raw.seams>\n"
             <<"Second mode derives seams from UV splits for offline diagnostic ONLY.\n";
}
int main(int argc,char** argv) {
    bool fromVT=argc==4 && std::string(argv[1])=="--from-vt";
    bool inplace=argc==4 && std::string(argv[1])=="--inplace";
    if((argc!=4)|| (std::string(argv[1])=="--help")) {usage();return 2;}
    if(inplace) {
        RepairStats st;
        bool changed=repairSeamFileInPlace(argv[2],argv[3],&st);
        std::cerr<<"AKG LOOP REPAIR INPLACE | "<<(changed?"REPAIRED":"UNCHANGED")
                 <<" | "<<st.reason<<"\n";
        std::cerr<<"  seams "<<st.oldEdges<<" -> "<<st.newEdges
                 <<" | islands "<<st.oldIslands<<" -> "<<st.newIslands
                 <<" | endpoints "<<st.danglingBefore<<" -> "<<st.danglingAfter<<"\n";
        return 0;
    }
    std::string obj=fromVT?argv[2]:argv[1];
    std::string out=argv[3];
    ParsedSeams raw;
    if(fromVT) {
        if(!seamsFromUV(obj,raw.seams)) {
            std::cerr<<"Could not derive raw UV cuts from OBJ vt indices\n";return 2;
        }
    } else if(!readSeams(argv[2],raw)) {
        std::cerr<<"Failed to read SEAM file\n";return 2;
    }
    RepairStats st;
    std::set<Edge> fixed=repairFromOBJ(obj,raw.seams,&st);
    if(!writeSeams(out,raw,fixed)) {
        std::cerr<<"Failed to write SEAM file\n";return 2;
    }
    std::cerr<<"AKG LOOP REPAIR | "<<(st.changed?"REPAIRED":"UNCHANGED")<<" | "<<st.reason<<'\n';
    std::cerr<<"  seams "<<st.oldEdges<<" -> "<<st.newEdges
             <<" | islands "<<st.oldIslands<<" -> "<<st.newIslands
             <<" | seam endpoints "<<st.danglingBefore<<" -> "<<st.danglingAfter<<'\n';
    if(st.changed) {
        std::cerr<<"  upper ring "<<st.upperPreviouslyCut<<"/"<<st.upperRingEdges
                 <<" -> full; lower ring "<<st.lowerPreviouslyCut<<"/"<<st.lowerRingEdges
                 <<" -> full; 4 connectors containing "<<st.connectorEdges<<" edges\n";
        std::cerr<<"  axis ["<<st.axis.x<<','<<st.axis.y<<','<<st.axis.z
                 <<"], stations "<<st.upperStation<<','<<st.lowerStation<<'\n';
    }
    return 0;
}
