#include "Lyrics.hpp"
#include "vendor/pugixml/pugixml.hpp"
#include <algorithm>
#include <cmath>
#include <iomanip>
#include <sstream>
#include <regex>
#include <stdexcept>

namespace fusion {
namespace {
long clockMs(const std::string& s) {
    static const std::regex time(R"(^(?:(\d{1,3}):)?(\d{1,4}):([0-5]\d)(?:[.:](\d{1,3}))?$)");
    static const std::regex units(R"(^(\d{1,7}(?:\.\d{1,3})?)(ms|s|m|h)$)");
    std::smatch m;
    if (std::regex_match(s,m,time)) {
        auto fraction=m[4].str()+"000";
        if(m[1].matched && std::stol(m[1])>24)return -1;
        return ((m[1].matched ? std::stol(m[1])*3600 : 0) + std::stol(m[2])*60 + std::stol(m[3]))*1000 + std::stol(fraction.substr(0,3));
    }
    if (std::regex_match(s,m,units)) {
        double factor=m[2]=="ms"?1:m[2]=="s"?1000:m[2]=="m"?60000:3600000;
        double result=std::stod(m[1])*factor;
        if (result<=2147483647) return std::lround(result);
    }
    return -1;
}
std::string quote(const std::string& s) {
    std::ostringstream o; o<<'"';
    for(unsigned char c:s) {
        if(c=='"'||c=='\\') o<<'\\'<<c;
        else if(c<32) o<<"\\u"<<std::hex<<std::setw(4)<<std::setfill('0')<<int(c);
        else o<<c;
    }
    return o.str()+'"';
}
std::string tag(pugi::xml_node n) {
    std::string name=n.name(); return name.substr(name.find(':')+1);
}
std::string xmlText(pugi::xml_node n,int depth=0) {
    if(depth>48) throw std::invalid_argument("TTML depth");
    if (n.type()==pugi::node_pcdata || n.type()==pugi::node_cdata) return n.value();
    if (tag(n)=="br") return "\n";
    std::string s; for (auto c:n.children()) s+=xmlText(c,depth+1); return s;
}
void paragraphs(pugi::xml_node n,long parent,Lyrics& l,int depth) {
    if(depth>48) throw std::invalid_argument("TTML depth");
    long start=clockMs(n.attribute("begin").value());
    long base=parent+(start<0?0:start);
    if(tag(n)=="p") {
        Line line{start<0 && base==0?-1:base,xmlText(n),{}};
        auto end=clockMs(n.attribute("end").value());
        if(end>=0) line.end=parent+end;
        for(auto child:n.children()) if(tag(child)=="span") {
            auto t=clockMs(child.attribute("begin").value());
            if(t>=0) line.words.push_back({base+t,xmlText(child)});
        }
        if (!line.text.empty()) l.lines.push_back(line);
    } else for(auto c:n.children()) paragraphs(c,base,l,depth+1);
}
}
Lyrics parse(const std::string& source) {
    if(source.size()>1024*1024) throw std::invalid_argument("Lyrics exceed 1 MiB");
    Lyrics result; long offset=0;
    size_t expandedBytes=0;
    auto content=source.substr(source.rfind("\xef\xbb\xbf",0)==0?3:0);
    auto first=content.find_first_not_of(" \r\n\t");
    if(first!=std::string::npos && content[first]=='<' && (content.find("<tt")!=std::string::npos || content.find(":tt")!=std::string::npos)) {
        pugi::xml_document doc;
        if(!doc.load_buffer(content.data(),content.size(),pugi::parse_default|pugi::parse_ws_pcdata)) throw std::invalid_argument("Invalid TTML");
        paragraphs(doc.document_element(),0,result,0);
    } else {
        std::istringstream stream(content); std::string raw;
        while(std::getline(stream,raw)){
            if (!raw.empty() && raw.back()=='\r') raw.pop_back();
            if(raw.empty()) continue;
            if(result.lines.size() >= 16000) throw std::invalid_argument("Too many lyric lines");
            static const std::regex shift(R"(^\[offset:([+-]?\d{1,7})\]$)", std::regex::icase);
            std::smatch m;
            if(raw.size()<35 && std::regex_match(raw,m,shift)){offset=std::stol(m[1]);continue;}
            std::vector<long> times; size_t i=0;
            while(i<raw.size() && raw[i]=='[') {
                auto end=raw.find(']',i); if(end==std::string::npos || end-i>16)break;
                auto t=clockMs(raw.substr(i+1,end-i-1)); if(t<0)break;
                times.push_back(t); i=end+1;
            }
            if(times.empty()){
                static const std::regex meta(R"(^\[(ar|al|ti|au|by|length|re|ve|la):)",std::regex::icase);
                if(!std::regex_search(raw,meta)) result.lines.push_back({-1,raw,{}});
                continue;
            }
            Line line{times.front(),"",{}};
            while(i<raw.size()) {
                auto a=raw.find('<',i); line.text+=raw.substr(i,a==std::string::npos?a:a-i);
                if(a==std::string::npos)break;
                auto b=raw.find('>',a); if(b==std::string::npos){line.text+=raw.substr(a);break;}
                auto t=b-a<18?clockMs(raw.substr(a+1,b-a-1)):-1;
                if(t<0){line.text+=raw.substr(a,b-a+1);i=b+1;continue;}
                auto next=raw.find('<',b+1);auto word=raw.substr(b+1,next==std::string::npos?next:next-b-1);
                if(!word.empty()){line.words.push_back({t,word});line.text+=word;}
                else if(next==std::string::npos) line.end=t;
                i=next;
            }
            const auto perLine = line.text.size() * 2 + line.words.size() * sizeof(Word) + sizeof(Line);
            const size_t limit = 8 * 1024 * 1024;
            if (times.size() > 16000 - result.lines.size() || times.size() > (limit - expandedBytes) / perLine)
                throw std::invalid_argument("Repeated lyrics exceed output limit");
            expandedBytes += perLine * times.size();
            for(auto t:times){auto copy=line;copy.ms=t;for(auto& w:copy.words)w.ms+=t-line.ms;if(copy.end>=0)copy.end+=t-line.ms;result.lines.push_back(std::move(copy));}
        }
    }
    if(std::any_of(result.lines.begin(),result.lines.end(),[](auto& l){return l.ms>=0;})){
        auto& v=result.lines;v.erase(std::remove_if(v.begin(),v.end(),[](auto& l){return l.ms<0;}),v.end());
        for(auto& l:v){l.ms=std::max(0L,l.ms-offset);for(auto& w:l.words)w.ms=std::max(0L,w.ms-offset);if(l.end>=0)l.end=std::max(0L,l.end-offset);}
        std::stable_sort(v.begin(),v.end(),[](auto& a,auto& b){return a.ms<b.ms;});
        result.mode=std::any_of(v.begin(),v.end(),[](auto& l){return !l.words.empty();})?"word":"line";
    }
    return result;
}
int Lyrics::active(long positionMs,long offsetMs)const{
    if(mode=="static")return -1;
    auto it=std::upper_bound(lines.begin(),lines.end(),positionMs+offsetMs,[](long t,auto& l){return t<l.ms;});
    if(it==lines.begin())return -1;
    --it;return it->end>=0 && positionMs+offsetMs>=it->end?-1:int(it-lines.begin());
}
std::string Lyrics::json()const{
    std::ostringstream o;o<<"{\"mode\":"<<quote(mode)<<",\"lines\":[";
    bool first=true;for(auto& l:lines){if(!first)o<<',';first=false;o<<"{\"ms\":"<<l.ms<<",\"end\":"<<l.end<<",\"text\":"<<quote(l.text)<<",\"words\":[";
        bool start=true;for(auto& w:l.words){if(!start)o<<',';start=false;o<<"{\"ms\":"<<w.ms<<",\"text\":"<<quote(w.text)<<"}";}o<<"]}";}
    return o.str()+"]}";
}
}
