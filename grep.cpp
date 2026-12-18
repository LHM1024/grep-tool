#include<cstddef>
#include<exception>
#include<filesystem>
#include<fstream>
#include<iostream>
#include<string>
#ifdef _WIN32
#include<cstdio>
#include<fcntl.h>
#include<io.h>
#include<windows.h>
#include<shellapi.h>
#endif
using namespace std;
namespace{
int usage(const char*program){
    cerr<<"Usage: "<<program<<" <file> <string>\n";
    return 2;
}
#ifdef _WIN32
string toUtf8(const wchar_t*text){
    if(text==nullptr)return{};
    const int length=WideCharToMultiByte(CP_UTF8,0,text,-1,nullptr,0,nullptr,nullptr);
    if(length<=1)return{};
    string result(static_cast<size_t>(length-1),'\0');
    WideCharToMultiByte(CP_UTF8,0,text,-1,result.data(),length,nullptr,nullptr);
    return result;
}
#endif
int grep(const filesystem::path&filePath,const string&displayPath,const string&pattern){
    ifstream input(filePath,ios::binary);
    if(!input){
        cerr<<"grep: cannot open '"<<displayPath<<"'\n";
        return 2;
    }
    string line;
    bool matched=false;
    while(getline(input,line)){
        if(line.find(pattern)==string::npos)continue;
        matched=true;
        cout.write(line.data(),static_cast<streamsize>(line.size()));
        cout.put('\n');
        if(!cout){
            cerr<<"grep: write error\n";
            return 2;
        }
    }
    if(input.bad()){
        cerr<<"grep: read error in '"<<displayPath<<"'\n";
        return 2;
    }
    return matched?0:1;
}
}
int main(int argc,char*argv[]){
#ifdef _WIN32
    (void)argc;
    (void)argv;
    if(_setmode(_fileno(stdout),_O_BINARY)==-1){
        cerr<<"grep: unable to set stdout to binary mode\n";
        return 2;
    }
    int wideArgc=0;
    wchar_t**wideArgv=CommandLineToArgvW(GetCommandLineW(),&wideArgc);
    if(wideArgv==nullptr){
        cerr<<"grep: unable to read command line arguments\n";
        return 2;
    }
    string program=wideArgc>0?toUtf8(wideArgv[0]):"grep";
    if(program.empty())program="grep";
    if(wideArgc!=3){
        cerr<<"grep: expected exactly two arguments\n";
        LocalFree(wideArgv);
        return usage(program.c_str());
    }
    filesystem::path filePath(wideArgv[1]);
    string displayPath=toUtf8(wideArgv[1]);
    string pattern=toUtf8(wideArgv[2]);
    LocalFree(wideArgv);
#else
    string program=(argc>0&&argv[0]!=nullptr)?argv[0]:"grep";
    if(program.empty())program="grep";
    if(argc!=3){
        cerr<<"grep: expected exactly two arguments\n";
        return usage(program.c_str());
    }
    filesystem::path filePath(argv[1]);
    string displayPath=argv[1];
    string pattern=argv[2];
#endif
    try{
        return grep(filePath,displayPath,pattern);
    }catch(const exception&error){
        cerr<<"grep: "<<error.what()<<'\n';
        return 2;
    }
}
