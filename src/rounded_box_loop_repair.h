#pragma once

// Conservative rounded-box fillet ring repair for RotateUV_AutoSeam.
// Self-contained C++17 header. No UV coordinates, 3ds Max SDK or third-party libs.
// Takes EXACT geometry indices output by the worker and returns matching 1-based
// OBJ vertex-index pairs. Does not change the mesh or any UI.
//
// Important: This is a deliberately scoped topology repair, not a replacement
// for a full global auto-UV solver. It only operates when it can verify a
// closed genus-0 rounded box, two incomplete cross-section rings, and four
// unbranched connecting seams. Otherwise it returns the input unchanged.

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstddef>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <limits>
#include <map>
#include <numeric>
#include <set>
#include <sstream>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace akg_autoseam {

struct Vec3 {
    double x = 0, y = 0, z = 0;
    Vec3 operator+(Vec3 b) const { return {x + b.x, y + b.y, z + b.z}; }
    Vec3 operator-(Vec3 b) const { return {x - b.x, y - b.y, z - b.z}; }
    Vec3 operator*(double s) const { return {x * s, y * s, z * s}; }
};
inline double dot(Vec3 a, Vec3 b) { return a.x*b.x + a.y*b.y + a.z*b.z; }
inline double len(Vec3 v) { return std::sqrt(dot(v,v)); }
inline Vec3 norm(Vec3 v) { double n=len(v); return n>1e-15 ? v*(1.0/n) : Vec3{}; }

// All vertex indices in this API are 1-based, matching the OBJ and SEAM format.
struct Edge {
    int a=0, b=0;
    Edge() = default;
    Edge(int x, int y) : a(std::min(x,y)), b(std::max(x,y)) {}
    bool operator==(Edge o) const { return a == o.a && b == o.b; }
    bool operator<(Edge o) const { return a < o.a || (a == o.a && b < o.b); }
};
struct EdgeHash {
    std::size_t operator()(Edge e) const noexcept {
        return (static_cast<std::uint64_t>(static_cast<std::uint32_t>(e.a))<<32) ^ static_cast<std::uint32_t>(e.b);
    }
};
struct Mesh {
    std::vector<Vec3> vertices; // 0-based in storage, external indices 1-based
    std::vector<std::vector<int>> faces;
    std::unordered_map<Edge, std::vector<int>, EdgeHash> edgeFaces;
    std::string error;
};
struct RepairStats {
    bool changed=false;
    std::string reason;
    int oldEdges=0, newEdges=0;
    int oldIslands=0, newIslands=0;
    int upperRingEdges=0, lowerRingEdges=0;
    int upperPreviouslyCut=0, lowerPreviouslyCut=0;
    int connectorEdges=0;
    int danglingBefore=0, danglingAfter=0;
    Vec3 axis{};
    double upperStation=0, lowerStation=0;
};

inline int parseIndex(std::string const& word, int vertexCount) {
    std::string pre=word.substr(0,word.find('/'));
    int x=0; try { x=std::stoi(pre); } catch(...) { return 0; }
    return x<0 ? (vertexCount + 1 + x) : x;
}
inline bool readOBJ(std::string const& path, Mesh& mesh) {
    std::ifstream in(path);
    if (!in) { mesh.error="Could not open OBJ: "+path; return false; }
    std::string line;
    while(std::getline(in,line)) {
        std::istringstream stream(line);
        std::string op; stream>>op;
        if(op=="v") {
            Vec3 p; if(stream>>p.x>>p.y>>p.z) mesh.vertices.push_back(p);
        } else if(op=="f") {
            std::vector<int> face; std::string term;
            while(stream>>term) {
                int v=parseIndex(term,static_cast<int>(mesh.vertices.size()));
                if(v<1 || v>static_cast<int>(mesh.vertices.size())) {
                    mesh.error="Invalid face vertex index"; return false;
                }
                face.push_back(v);
            }
            if(face.size()<3) { mesh.error="Non-triangle face"; return false; }
            mesh.faces.push_back(std::move(face));
        }
    }
    if(mesh.vertices.size()<8 || mesh.faces.size()<8) {
        mesh.error="Mesh too small for fillet-ring repair"; return false;
    }
    for(std::size_t i=0;i<mesh.faces.size();++i) {
        auto const& f=mesh.faces[i];
        for(std::size_t j=0;j<f.size();++j) {
            Edge e(f[j],f[(j+1)%f.size()]);
            if(e.a==e.b) { mesh.error="Degenerate edge"; return false; }
            mesh.edgeFaces[e].push_back(static_cast<int>(i));
        }
    }
    return true;
}
inline int islands(Mesh const& mesh, std::set<Edge> const& seams) {
    std::vector<std::vector<int>> adj(mesh.faces.size());
    for(auto const& entry: mesh.edgeFaces) {
        if(entry.second.size()!=2 || seams.find(entry.first)!=seams.end()) continue;
        auto const& ff=entry.second;
        adj[ff[0]].push_back(ff[1]); adj[ff[1]].push_back(ff[0]);
    }
    std::vector<unsigned char> visited(mesh.faces.size(),0);
    int count=0;
    for(std::size_t start=0;start<adj.size();++start) {
        if(visited[start]) continue;
        ++count;
        std::vector<int> stack{static_cast<int>(start)};
        visited[start]=1;
        for(std::size_t i=0;i<stack.size();++i) {
            for(int b:adj[stack[i]]) if(!visited[b]) {
                visited[b]=1; stack.push_back(b);
            }
        }
    }
    return count;
}
inline int seamDangling(std::set<Edge> const& seams) {
    std::unordered_map<int,int> degree;
    for(auto e:seams) {++degree[e.a];++degree[e.b];}
    int n=0; for(auto const& d:degree) if(d.second==1) ++n;
    return n;
}

// Symmetric 3x3 covariance eigenvectors, computed by Jacobi rotation.
// The world axes are also tested so perfect coordinate alignment is never lost.
inline std::vector<Vec3> candidateAxes(Mesh const& mesh) {
    Vec3 mean{};
    for(Vec3 p:mesh.vertices) mean=mean+p;
    mean=mean*(1.0/static_cast<double>(mesh.vertices.size()));
    double a[3][3]{};
    for(Vec3 p:mesh.vertices) {
        Vec3 q=p-mean; double v[]={q.x,q.y,q.z};
        for(int i=0;i<3;i++) for(int j=0;j<3;j++) a[i][j]+=v[i]*v[j];
    }
    double basis[3][3]={{1,0,0},{0,1,0},{0,0,1}};
    for(int i=0;i<40;++i) {
        int p=0,q=1;
        for(int x=0;x<3;x++) for(int y=x+1;y<3;y++)
            if(std::abs(a[x][y])>std::abs(a[p][q])) {p=x;q=y;}
        if(std::abs(a[p][q])<1e-14) break;
        // Symmetric Jacobi similarity rotation: A <- J^T A J.
        // Do not rotate full rows and then full columns in place; doing so
        // reuses already-mutated off-diagonal coefficients.
        double apq=a[p][q], app=a[p][p], aqq=a[q][q];
        double tau=(aqq-app)/(2.0*apq);
        double t=(tau>=0?1.0:-1.0)/(std::abs(tau)+std::sqrt(1.0+tau*tau));
        double c=1.0/std::sqrt(1.0+t*t), s=t*c;
        for(int k=0;k<3;k++) {
            if(k!=p && k!=q) {
                double aik=a[k][p],akq=a[k][q];
                a[k][p]=a[p][k]=c*aik-s*akq;
                a[k][q]=a[q][k]=s*aik+c*akq;
            }
            double bx=basis[k][p],by=basis[k][q];
            basis[k][p]=c*bx-s*by;
            basis[k][q]=s*bx+c*by;
        }
        a[p][p]=app-t*apq;
        a[q][q]=aqq+t*apq;
        a[p][q]=a[q][p]=0.0;
    }
    std::vector<Vec3> axes = {{1,0,0},{0,1,0},{0,0,1}};
    for(int i=0;i<3;i++) {
        Vec3 v=norm({basis[0][i],basis[1][i],basis[2][i]});
        bool unique=true;
        for(Vec3 a:axes) if(std::abs(dot(v,a))>0.999999) unique=false;
        if(unique) axes.push_back(v);
    }
    return axes;
}

struct Ring {
    double station=0;
    std::vector<int> order; // cyclic perimeter vertex order
    std::set<Edge> edges;
    int support=0;
};
inline double median(std::vector<double> vals) {
    if(vals.empty()) return 0;
    std::sort(vals.begin(),vals.end());
    std::size_t n=vals.size();
    return n%2 ? vals[n/2] : 0.5*(vals[n/2-1]+vals[n/2]);
}
inline bool hasFourLongSides(Ring const& r, Mesh const& m) {
    if(r.edges.size()<8) return false;
    std::vector<double> ls;ls.reserve(r.edges.size());
    for(Edge e:r.edges) ls.push_back(len(m.vertices[e.a-1]-m.vertices[e.b-1]));
    double med=median(ls);
    if(med<1e-14) return false;
    int longCount=0;
    for(double l:ls) if(l>med*2.6) ++longCount;
    // Rounded rectangular sections should have four dominant straight sides.
    // A cylinder / sphere ring has roughly equal edge lengths and is rejected.
    return longCount==4;
}
inline std::vector<Ring> findRings(Mesh const& mesh, std::set<Edge> const& seams,
                                   Vec3 axis, double stationTolerance) {
    struct Planar { double station; Edge edge; };
    std::vector<Planar> pe;
    pe.reserve(mesh.edgeFaces.size());
    for(auto const& ee:mesh.edgeFaces) {
        // Only manifold geometry edges, never polygon triangulation-only cap diagonals.
        if(ee.second.size()!=2) continue;
        auto e=ee.first;
        double a=dot(mesh.vertices[e.a-1],axis);
        double b=dot(mesh.vertices[e.b-1],axis);
        if(std::abs(a-b)<=stationTolerance)
            pe.push_back({0.5*(a+b),e});
    }
    std::sort(pe.begin(),pe.end(),[](auto a, auto b){return a.station<b.station;});
    std::vector<Ring> rings;
    for(std::size_t i=0;i<pe.size();) {
        std::size_t j=i+1;
        while(j<pe.size() && std::abs(pe[j].station-pe[i].station)<=stationTolerance) ++j;
        std::unordered_map<int,std::vector<int>> adj;
        for(std::size_t k=i;k<j;k++) {
            Edge e=pe[k].edge;
            adj[e.a].push_back(e.b); adj[e.b].push_back(e.a);
        }
        std::unordered_set<int> seen;
        for(auto const& a:adj) {
            int start=a.first;
            if(!seen.insert(start).second) continue;
            std::vector<int> component{start};
            for(std::size_t k=0;k<component.size();++k)
                for(int b:adj[component[k]]) if(seen.insert(b).second) component.push_back(b);
            if(component.size()<8) continue;
            bool isCycle=true;
            for(int v:component) if(adj[v].size()!=2) {isCycle=false;break;}
            if(!isCycle) continue;
            Ring r;r.station=pe[i].station;
            r.order.push_back(start);
            int prev=0, curr=start;
            for(std::size_t k=0;k<=component.size();++k) {
                int a0=adj[curr][0],a1=adj[curr][1];
                int next=(a0==prev?a1:a0);
                r.edges.insert(Edge(curr,next));
                if(next==start) break;
                r.order.push_back(next);
                prev=curr; curr=next;
            }
            if(r.edges.size()!=component.size() || r.order.size()!=component.size()) continue;
            if(!hasFourLongSides(r,mesh)) continue;
            for(Edge e:r.edges) if(seams.count(e)) ++r.support;
            rings.push_back(std::move(r));
        }
        i=j;
    }
    return rings;
}

struct Connectors { std::set<Edge> edges; int nPaths=0; bool okay=false; };
inline Connectors findFourConnectingPaths(Mesh const& mesh,
               std::set<Edge> const& raw, Ring const& high, Ring const& low,
               Vec3 axis,double tol) {
    Connectors out;
    std::unordered_set<int> top(high.order.begin(),high.order.end());
    std::unordered_set<int> bottom(low.order.begin(),low.order.end());
    std::unordered_map<int,std::vector<int>> adj;
    std::set<Edge> candidates;
    for(Edge e:raw) {
        if(!mesh.edgeFaces.count(e)) continue;
        double x=dot(mesh.vertices[e.a-1],axis);
        double y=dot(mesh.vertices[e.b-1],axis);
        if(std::abs(x-y)<=tol*2) continue;
        if(x>=low.station-tol && x<=high.station+tol &&
           y>=low.station-tol && y<=high.station+tol) {
            candidates.insert(e);
            adj[e.a].push_back(e.b);adj[e.b].push_back(e.a);
        }
    }
    std::unordered_set<int> seen;
    std::vector<int> topEndpoints,bottomEndpoints;
    for(auto const& a:adj) {
        int start=a.first;
        if(!seen.insert(start).second) continue;
        std::vector<int> vertices{start};
        for(std::size_t k=0;k<vertices.size();++k)
            for(int b:adj[vertices[k]]) if(seen.insert(b).second) vertices.push_back(b);
        // Branches or interior dangling seams mean we cannot infer a safe reroute.
        int ep1=0,ep2=0; bool valid=true;
        for(int v:vertices) {
            if(adj[v].size()==1) {if(!ep1)ep1=v;else if(!ep2)ep2=v;else valid=false;}
            else if(adj[v].size()!=2)valid=false;
        }
        if(!valid || !ep1 || !ep2) return out;
        int hi=top.count(ep1)?ep1:(top.count(ep2)?ep2:0);
        int lo=bottom.count(ep1)?ep1:(bottom.count(ep2)?ep2:0);
        if(!hi || !lo || hi==lo) return out;
        topEndpoints.push_back(hi);bottomEndpoints.push_back(lo);
        // Walk from upper to lower end and confirm strictly monotone station.
        int last=0,v=hi,nEdges=0;
        while(v!=lo) {
            int next=0;
            for(int u:adj[v]) if(u!=last) {next=u;break;}
            if(!next) return out;
            double before=dot(mesh.vertices[v-1],axis);
            double after=dot(mesh.vertices[next-1],axis);
            if(after>before-tol*0.25) return out;
            out.edges.insert(Edge(v,next));
            last=v;v=next;
            if(++nEdges>static_cast<int>(vertices.size())) return out;
        }
        ++out.nPaths;
    }
    if(out.nPaths!=4) return out;
    // Non-crossing distribution: all four paths should attach around the ring,
    // never clustered on a single corner. Require four separated arc positions.
    auto isSpread=[&](Ring const& r,std::vector<int> const& ends)->bool {
        std::vector<int> offsets;
        for(int ep:ends) {
            auto it=std::find(r.order.begin(),r.order.end(),ep);
            if(it==r.order.end())return false;
            offsets.push_back(static_cast<int>(it-r.order.begin()));
        }
        std::sort(offsets.begin(),offsets.end());
        for(int k=0;k<4;k++) {
            int gap=offsets[(k+1)%4]-offsets[k];
            if(gap<=0) gap+=static_cast<int>(r.order.size());
            if(gap<std::max(1,static_cast<int>(r.order.size()/12)) ||
               gap>static_cast<int>(std::ceil(static_cast<double>(r.order.size())*0.45))) return false;
        }
        return true;
    };
    if(!isSpread(high,topEndpoints) || !isSpread(low,bottomEndpoints))return out;
    out.okay=true;
    return out;
}

inline bool allClosedGenusZero(Mesh const& m) {
    if(m.edgeFaces.size()<12) return false;
    for(auto const& e:m.edgeFaces) if(e.second.size()!=2) return false;
    int nv=static_cast<int>(m.vertices.size());
    int ne=static_cast<int>(m.edgeFaces.size());
    int nf=static_cast<int>(m.faces.size());
    if(nv-ne+nf!=2) return false;
    // Euler alone is insufficient: ensure all vertex-edge components connected.
    std::vector<std::vector<int>> adj(m.vertices.size()+1);
    for(auto const& e:m.edgeFaces) {
        adj[e.first.a].push_back(e.first.b);
        adj[e.first.b].push_back(e.first.a);
    }
    int root=0;
    for(int i=1;i<=nv;i++) if(!adj[i].empty()) {root=i;break;}
    if(!root)return false;
    std::vector<unsigned char> seen(m.vertices.size()+1,0);
    seen[root]=1; std::vector<int> stack{root};
    for(std::size_t k=0;k<stack.size();++k)
        for(int v:adj[stack[k]]) if(!seen[v]) {seen[v]=1;stack.push_back(v);}
    for(int i=1;i<=nv;i++) if(!seen[i])return false;
    return true;
}

inline std::set<Edge> repairRoundedBoxLoops(Mesh const& mesh,
             std::set<Edge> const& input, RepairStats* pStats=nullptr) {
    RepairStats local;
    RepairStats& st=pStats?*pStats:local;
    st=RepairStats{};
    st.oldEdges=static_cast<int>(input.size());
    st.newEdges=st.oldEdges;
    if(!allClosedGenusZero(mesh)) {
        st.reason="Not a single closed genus-0 manifold; leaving seams unchanged.";
        return input;
    }
    for(Edge e:input) if(e.a<1 || e.b>static_cast<int>(mesh.vertices.size()) || !mesh.edgeFaces.count(e)) {
        st.reason="Invalid raw seam edge index or triangulation mismatch; unchanged.";
        return input;
    }
    st.oldIslands=islands(mesh,input);
    st.danglingBefore=seamDangling(input);
    Vec3 minP=mesh.vertices.front(),maxP=minP;
    for(Vec3 p:mesh.vertices) {
        minP.x=std::min(minP.x,p.x);minP.y=std::min(minP.y,p.y);minP.z=std::min(minP.z,p.z);
        maxP.x=std::max(maxP.x,p.x);maxP.y=std::max(maxP.y,p.y);maxP.z=std::max(maxP.z,p.z);
    }
    double diag=len(maxP-minP);
    if(diag<1e-12) {st.reason="Degenerate bounds; unchanged.";return input;}
    double tol=std::max(1e-8,diag*5e-5);
    double best=-1e12;
    std::set<Edge> bestSeams;
    Ring bestHigh,bestLow;
    Connectors bestConn;
    Vec3 bestAxis{};
    int bestComponents=0;
    for(Vec3 axis:candidateAxes(mesh)) {
        auto rings=findRings(mesh,input,axis,tol);
        double minS=1e30,maxS=-1e30;
        for(Vec3 v:mesh.vertices) {
            double s=dot(v,axis);minS=std::min(s,minS);maxS=std::max(s,maxS);
        }
        for(std::size_t i=0;i<rings.size();++i) for(std::size_t j=i+1;j<rings.size();++j) {
            Ring const& high=(rings[i].station>rings[j].station)?rings[i]:rings[j];
            Ring const& low=(rings[i].station>rings[j].station)?rings[j]:rings[i];
            if(high.edges.size()!=low.edges.size()) continue;
            if(high.station-low.station<0.20*(maxS-minS)) continue;
            if(high.support<static_cast<int>(std::ceil(static_cast<double>(high.edges.size())*0.55)) ||
               low.support<static_cast<int>(std::ceil(static_cast<double>(low.edges.size())*0.55))) continue;
            Connectors conn=findFourConnectingPaths(mesh,input,high,low,axis,tol);
            if(!conn.okay)continue;
            std::set<Edge> replacement=high.edges;
            replacement.insert(low.edges.begin(),low.edges.end());
            replacement.insert(conn.edges.begin(),conn.edges.end());
            int nIslands=islands(mesh,replacement);
            if(nIslands!=6 || seamDangling(replacement)!=0) continue;
            // The worker may emit a structurally incomplete cut graph (even
            // a single face-connected island), so do not require six PREexisting
            // islands. But reject already excessively fragmented proposals.
            if(st.oldIslands>8)continue;
            if(replacement==input)continue;
            int kept=0;
            for(Edge e:replacement) if(input.count(e))++kept;
            // Global score rewards coherent, previously supported complete rings
            // and discourages gratuitous changes. Paths are retained verbatim.
            double score=2.0*(high.support+low.support)
                       +0.5*kept
                       -0.15*static_cast<double>(input.size()+replacement.size()-2*kept);
            if(score>best) {
                best=score;bestSeams=std::move(replacement);
                bestHigh=high;bestLow=low;bestConn=conn;
                bestAxis=axis;bestComponents=nIslands;
            }
        }
    }
    if(bestSeams.empty()) {
        st.reason="No safe complete ring pair with four verified vertical paths; unchanged.";
        st.newIslands=st.oldIslands;
        st.danglingAfter=st.danglingBefore;
        return input;
    }
    st.changed=true;
    st.reason="Replaced fragmented fillet bands with two complete horizontal perimeter loops and four connected vertical paths.";
    st.newEdges=static_cast<int>(bestSeams.size());
    st.newIslands=bestComponents;
    st.upperRingEdges=static_cast<int>(bestHigh.edges.size());
    st.lowerRingEdges=static_cast<int>(bestLow.edges.size());
    st.upperPreviouslyCut=bestHigh.support;
    st.lowerPreviouslyCut=bestLow.support;
    st.connectorEdges=static_cast<int>(bestConn.edges.size());
    st.danglingAfter=seamDangling(bestSeams);
    st.axis=bestAxis;
    st.upperStation=bestHigh.station;
    st.lowerStation=bestLow.station;
    return bestSeams;
}

// Single-call integration hook for worker's emit phase.
inline std::set<Edge> repairFromOBJ(std::string const& objInput,
             std::set<Edge> const& rawSeams, RepairStats* stats=nullptr) {
    Mesh mesh;
    if(!readOBJ(objInput,mesh)) {
        if(stats) { *stats=RepairStats{}; stats->reason=mesh.error; }
        return rawSeams;
    }
    return repairRoundedBoxLoops(mesh,rawSeams,stats);
}

// One-call worker integration after its .seams stream has been CLOSED.
// This does not need any access to the worker's internal seam data types.
// If the conservative planner cannot prove a safe repair, it does nothing.
// Metadata and the original file are preserved on non-repair paths.
inline bool repairSeamFileInPlace(std::string const& objPath,
                   std::string const& seamPath, RepairStats* diagnostics=nullptr) {
    RepairStats local;
    RepairStats& st=diagnostics?*diagnostics:local;
    st=RepairStats{};
    std::ifstream file(seamPath);
    if(!file) {st.reason="Worker seam file does not exist; unchanged.";return false;}
    std::vector<std::string> original;
    std::set<Edge> before;
    std::string line;
    bool hadSeams=false;
    while(std::getline(file,line)) {
        original.push_back(line);
        std::istringstream ss(line);std::string op;ss>>op;
        if(op=="SEAM") {
            int a=0,b=0;
            if(!(ss>>a>>b) || a<1 || b<1 || a==b) {
                st.reason="Malformed worker SEAM line; unchanged.";return false;
            }
            before.insert(Edge(a,b));hadSeams=true;
        }
    }
    if(!hadSeams) {st.reason="No raw SEAM lines; unchanged.";return false;}
    std::set<Edge> after=repairFromOBJ(objPath,before,&st);
    if(!st.changed || after==before)return false;
    const std::string tmpPath=seamPath+".akg_tmp";
    const std::string backup=seamPath+".akg_backup";
    {
        std::ofstream out(tmpPath,std::ios::out|std::ios::trunc);
        if(!out) {st.changed=false;st.reason="Cannot create temp seam file; unchanged.";return false;}
        bool wroteNew=false;
        for(auto const& rawLine:original) {
            std::istringstream words(rawLine);std::string op;words>>op;
            if(op=="SEAM") {
                if(!wroteNew) {
                    for(Edge e:after)out<<"SEAM "<<e.a<<' '<<e.b<<'\n';
                    wroteNew=true;
                }
            } else if(op=="SEAMS" || op=="SEAM_COUNT") {
                out<<op<<' '<<after.size()<<'\n';
            } else {
                out<<rawLine<<'\n';
            }
        }
        out.flush();
        if(!out) {
            std::remove(tmpPath.c_str());
            st.changed=false;st.reason="Could not write complete repaired seam output; unchanged.";
            return false;
        }
    }
    // Safe swap, compatible with MSVC/Windows. Unlike removing the old file
    // first, the backup can be restored if the replacement rename fails.
    std::remove(backup.c_str());
    if(std::rename(seamPath.c_str(),backup.c_str())!=0) {
        std::remove(tmpPath.c_str());
        st.changed=false;st.reason="Cannot safely back up seam file; unchanged.";
        return false;
    }
    if(std::rename(tmpPath.c_str(),seamPath.c_str())!=0) {
        std::rename(backup.c_str(),seamPath.c_str());
        std::remove(tmpPath.c_str());
        st.changed=false;st.reason="Seam output replacement failed; original restored where possible.";
        return false;
    }
    std::remove(backup.c_str());
    return true;
}

} // namespace akg_autoseam
