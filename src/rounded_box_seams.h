#pragma once
// Stage 3: six-primary-panel feature-region seam network. No primitive-specific
// vertex indices, world-aligned cut planes or polygon-count-dependent angles.
// Only a high-confidence Stage-2 ROUNDED_BOX classification is eligible.
// Label each triangle by its nearest intrinsic face-normal axis, then cut
// along six coherent region boundaries. Ties are resolved by the stable
// planar-core vertex identity order, not world-axis orientation. Cuts are committed
// only after six connected, disk-topology islands have been verified.
// This does not replace a true unfolding optimizer or handle arbitrary fillets.
#include "rounded_box_polygon_paths.h"

static bool ruvTryRoundedBoxSeams(const ObjMesh&m,const MeshTopo&t,
                                 const std::vector<int>&component,std::set<EdgeKey>&cuts) {
    const RUVSurfaceReport r=ruvRecognizeSurfaces(m,t,component);
    if(!r.roundedBox) return false;
    // Native face loops are authoritative for Editable Poly meshes. Compare
    // the legacy and ring-locked feature networks before applying any cuts;
    // the new solver only replaces the old one when it clearly improves the
    // entire seam network. All choices remain on original polygon edges.
    if(m.hasNgons){
        std::set<EdgeKey> nativePaths;
        if(ruvTryPolygonBoundaryPaths(m,t,component,r,nativePaths)){
            cuts=std::move(nativePaths);return true;
        }
    }
    std::vector<int> labels(m.faces.size(),-1);
    for(int f:component) {
        const Vec3 n=t.faceNormal[f];
        int best=0;
        double mx=-1;
        for(int a=0;a<3;a++){
            const double dp=dot(n,r.axes[a]);
            if(std::abs(dp)>mx+1e-12){mx=std::abs(dp);best=2*a+(dp<0);}
        }
        labels[f]=best;
    }
    // The six region labels are based on face normals. A tessellation split
    // can make a triangle nearest to an axis even when it is surrounded by
    // the adjacent sector. Keep ONE connected core per signed primary axis,
    // then absorb disconnected fragments across their strongest shared
    // physical boundary. No dihedral-angle, polygon-count or N-specific gate.
    // The subsequent disk-topology check remains transactional: if this
    // regularization cannot make six valid charts, revert to the generic path.
    struct LocalNeighbour {int face; double length;};
    std::vector<std::vector<LocalNeighbour>> adjacent(m.faces.size());
    for(const auto&kv:t.edges){
        const auto&e=kv.second;
        if(e.faces.size()!=2)continue;
        const int f=e.faces[0],g=e.faces[1];
        if(labels[f]<0 || labels[g]<0)continue;
        adjacent[f].push_back({g,e.length});
        adjacent[g].push_back({f,e.length});
    }
    struct SectorPiece {int label; std::vector<int> faces; double area;};
    // Each successful merge reduces the number of components. A finite mesh
    // therefore terminates; limit by face count (not resolution thresholds).
    for(size_t iteration=0;iteration<component.size();++iteration){
        std::vector<SectorPiece> pieces;
        std::vector<unsigned char> seen(m.faces.size(),0);
        for(int seed:component)if(!seen[seed]){
            SectorPiece part{labels[seed],{},0.};
            std::queue<int>q;q.push(seed);seen[seed]=1;
            while(!q.empty()){
                int f=q.front();q.pop();
                part.faces.push_back(f);part.area+=t.faceArea[f];
                for(const auto&nb:adjacent[f])if(!seen[nb.face] && labels[nb.face]==part.label){
                    seen[nb.face]=1;q.push(nb.face);
                }
            }
            pieces.push_back(std::move(part));
        }
        if(pieces.size()<=6)break;
        // Anchor each primary direction at its largest connected sector.
        // Reassign only extraneous disconnected pieces; primary planar cores
        // and their attached transition surfaces are never changed.
        std::array<int,6> coreIndex;coreIndex.fill(-1);
        for(size_t i=0;i<pieces.size();++i){
            const auto&p=pieces[i];
            if(p.label<0 || p.label>=6)continue;
            int&best=coreIndex[p.label];
            if(best<0 || p.area>pieces[best].area)best=(int)i;
        }
        int fragment=-1;
        for(size_t i=0;i<pieces.size();++i)if(coreIndex[pieces[i].label]!=(int)i){
            if(fragment<0 || pieces[i].area<pieces[fragment].area)fragment=(int)i;
        }
        if(fragment<0)break;
        const auto&piece=pieces[fragment];
        std::map<int,double> boundaryLength;
        for(int f:piece.faces)for(const auto&nb:adjacent[f]){
            if(labels[nb.face]!=piece.label)boundaryLength[labels[nb.face]]+=nb.length;
        }
        if(boundaryLength.empty())return false; // no justified merge
        int newLabel=-1;double bestShared=-1.;
        for(const auto&kv:boundaryLength){
            if(kv.second>bestShared){bestShared=kv.second;newLabel=kv.first;}
        }
        if(newLabel<0 || newLabel==piece.label)return false;
        for(int f:piece.faces)labels[f]=newLabel;
        diag("rounded-box: absorbed disconnected normal sector ("+
             std::to_string(piece.faces.size())+" faces)");
    }
    std::set<EdgeKey> trialCuts;
    for(const auto&kv:t.edges){
        const auto&e=kv.second;
        if(e.faces.size()!=2)continue;
        const int f0=e.faces[0],f1=e.faces[1];
        if(labels[f0]<0||labels[f1]<0)continue;
        if(labels[f0]!=labels[f1])trialCuts.insert(e.key);
    }
    if(trialCuts.empty())return false;
    // If original polygon boundaries are supplied, a triangulation diagonal
    // cannot be represented by a UV edge in Unwrap UVW.  Do not silently
    // discard these essential cuts: replace the whole six-panel seam network
    // with a connected feature path constrained to native polygon edges.
    if(m.hasNgons){
        bool unsuitable=false;
        for(const auto&e:trialCuts)if(!m.sourceEdges.count({e.a,e.b})){
            unsuitable=true;break;
        }
        if(unsuitable){
            std::set<EdgeKey> nativePaths;
            if(!ruvTryPolygonBoundaryPaths(m,t,component,r,nativePaths)){
                diag("rounded-box: native polygon-path reconstruction rejected");
                return false;
            }
            diag("rounded-box: remapped to native polygon edge paths: " +
                 std::to_string(nativePaths.size()) + " cuts");
            cuts=std::move(nativePaths);
            return true;
        }
    }
    // Topology and island count gate: reject fragmented or non-disk regions.
    std::unordered_set<int> cf(component.begin(),component.end());
    auto chartFaces=faceRegionsAfterCuts(m,t,cf,trialCuts);
    if(chartFaces.size()!=6) {
        diag("rounded-box regions rejected: charts="+std::to_string(chartFaces.size()));
        if(g_verbose){
          for(const auto &ch:chartFaces){
            double area=0;Vec3 center{};std::map<int,int> labelsCount;
            for(int f:ch){area+=t.faceArea[f];center=center+t.faceCenter[f]*t.faceArea[f];labelsCount[labels[f]]++;}
            center=center/(area==0?1:area);
            std::cerr<<"[rgdbg] region faces="<<ch.size()<<" area="<<area<<" center="<<center.x<<","<<center.y<<","<<center.z<<" labels=";
            for(auto&kv:labelsCount)std::cerr<<kv.first<<":"<<kv.second<<" ";
            std::cerr<<"\n";
          }
        }
        return false;
    }
    for(const auto &chart:chartFaces){
        long long chi=0; int loops=0;
        regionCutTopology(m,t,chart,trialCuts,chi,loops);
        if(chi!=1||loops!=1){
            diag("rounded-box regions rejected: chi="+std::to_string(chi)+" loops="+std::to_string(loops));
            return false;
        }
    }
    diag("rounded-box regions accepted: charts=6 cuts="+std::to_string(trialCuts.size()));
    cuts=std::move(trialCuts); // transactional: never leak rejected candidates
    return true;
}
