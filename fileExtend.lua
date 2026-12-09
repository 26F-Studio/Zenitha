if not love.filesystem then
    LOG("FILE lib is not loaded (need love.filesystem)")
    return setmetatable({},{
        __index=function(_,k)
            error("attempt to use FILE."..k..", but FILE lib is not loaded (need love.filesystem)")
        end,
    })
end

local fs=love.filesystem
local FILE={}

---Check if a file exists
---@param path string
---@param filterType? love.FileType
---@return {type: love.FileType, size: number, modtime: number}
function FILE.exist(path,filterType)
    return fs.getInfo(path,filterType)
end

---Check if a file is safe to read (in project, not save directory)
---@param file string
function FILE.isSafe(file)
    local realDir=fs.getRealDirectory(file)
    return realDir and realDir~=fs.getSaveDirectory()
end

---Prepare directory(ies) for future use.
---
---1. If it doesn't exist, create a directory
---2. If there's a file with the name, **DELETE** it and create a directory
---3. (Else) do nothing (it might be a directory/symlink/device)
---@param name string | string[]
function FILE.createDirectory(name)
    if type(name)=='table' then
        for i=1,#name do
            if type(name[i])=='string' then
                FILE.createDirectory(name[i])
            end
        end
    elseif type(name)=='string' then
        local info=love.filesystem.getInfo(name)
        if not info then
            love.filesystem.createDirectory(name)
        elseif info.type=='file' then
            love.filesystem.remove(name)
            love.filesystem.createDirectory(name)
        end
    end
end

---Load a file with a specified mode
---
---(Auto detect if mode not given, may not accurate)
---
---Note: crash on any error
---@param path string
---@param args? string | '-luaon' | '-lua' | '-json' | '-string' | '-project' | '-savedir'
---@param venv? table Used as environment for LuaON
---@return any
function FILE.load(path,args,venv)
    if not args then args='' end
    assert(fs.getInfo(path),"FILE.load: File not exist")

    local inProj=FILE.isSafe(path)
    assert(not (STRING.sArg(args,'-project') and not inProj),"FILE.load: File is not in project")
    assert(not (STRING.sArg(args,'-savedir') and inProj),"FILE.load: File is not in save directory")

    local F=fs.newFile(path)
    assert(F:open('r'),"FILE.load: Open error")
    local s=F:read()
    F:close()
    local mode=
        STRING.sArg(args,'-luaon') and 'luaon' or
        STRING.sArg(args,'-lua') and 'lua' or
        STRING.sArg(args,'-json') and 'json' or
        STRING.sArg(args,'-string') and 'string' or

        s:sub(1,9):find('return%s*%{') and 'luaon' or
        (s:sub(1,1)=='[' and s:sub(-1)==']' or s:sub(1,1)=='{' and s:sub(-1)=='}') and 'json' or
        'string'

    if mode=='luaon' then
        s=(s:match("^%s*{") and "return" or "")..s
        local func,err_mes=loadstring(s,path)
        assert(func,"FILE.load: Decode error: "..(err_mes or "<placeholer>"))
        setfenv(func,venv or {})
        local suc,res=pcall(func)
        assert(suc,"FILE.load: Run error: "..tostring(res))
        assert(res,"FILE.load: No return value")
        return res
    elseif mode=='lua' then
        local func,err_mes=loadstring(s,path)
        assert(func,"FILE.load: Compile error: "..(err_mes or "<placeholer>"))
        return func()
    elseif mode=='json' then
        local suc,res=pcall(JSON.decode,s)
        assert(suc,"FILE.load: Decode error: "..tostring(res))
        return res
    elseif mode=='string' then
        return s
    else
        error("FILE.load: Unknown mode")
    end
end

---Same as FILE.load but returns nil on any type of error
---
---Note: in -lua mode, only first return value is returned
---@param path string
---@param args? string | '-luaon' | '-lua' | '-json' | '-string' | '-project' | '-savedir'
---@param venv? table Used as environment for LuaON
---@return any
function FILE.safeLoad(path,args,venv)
    local suc,res=pcall(FILE.load,path,args,venv)
    if suc then return res end
end

---Save table(string) to a file
---
---(Default dump method for table is JSON)
---
---Note: crash on any error
---@param data any
---@param path string
---@param args? string | '-luaon' | '-json' | '-string' | '-expand'
function FILE.save(data,path,args)
    if not args then args='' end

    if type(data)=='table' then
        local suc
        if STRING.sArg(args,'-luaon') then
            local expand=STRING.sArg(args,'-expand')
            suc,data=pcall(expand and TABLE.dump or TABLE.dumpDeflate,data)
            assert(suc,"FILE.save: Luaon-encoding error: "..data)
            data=(expand and "return " or "return")..data
        else
            suc,data=pcall(JSON.encode,data)
            assert(suc,"FILE.save: Json-encoding error: "..data)
        end
    elseif type(data)~='string' then
        error("FILE.save: data need table | string")
    end

    local F=fs.newFile(path)
    assert(F:open('w'),"FILE.save: Open error")
    F:write(data)
    F:flush()
    F:close()
end

---Same as FILE.save but returns error message on any type of error
---@param data any
---@param path string
---@param args? string | '-json' | '-luaon' | '-expand'
---@return string? errorMessage
function FILE.safeSave(data,path,args)
    local suc,err=pcall(FILE.save,data,path,args)
    if not suc then return err end
end

---@enum (key) Zenitha.folderDeleteMode
local folderMode={
    all=true,
    clear=true,
    keepFolder=true,
    shallow=true,
    __=true,
}

---@param path1 string must be a file
---@param path2 string
function FILE.copy(path1,path2)
    local f1,f2=fs.newFile(path1),fs.newFile(path2)
    assert(f1:open('r'))
    assert(f2:open('w'))
    f2:write(f1:read())
    f1:close(); f1:release()
    f2:close(); f2:release()
end

---Deleta a file / folder / symlink (other types are ignored)
---@param path string
---@param mode? Zenitha.folderDeleteMode (only available for folder) `'all'` (default option) - delete whole folder, `'clear'` - delete everything in folder, `'keepFolder'` - keep folder structure, `'shallow'` - only delete files in first layer
---@param rmSymlink? boolean if true, delete symlink
---@return boolean? success always `nil` when deleting folder with `'keepFolder'` or `'shallow'` mode
function FILE.delete(path,mode,rmSymlink)
    if mode==nil then mode='all' end
    assert(folderMode[mode],"FILE.delete: mode need 'all' | 'clear' | 'keepFolder' | 'clear' | 'shallow'")

    if path~='' and (FILE.isSafe(path) or not fs.getInfo(path)) then return false end

    local t=fs.getInfo(path).type
    if t=='file' then
        return fs.remove(path)
    elseif t=='directory' then
        if mode=='__' then return end
        for _,name in next,fs.getDirectoryItems(path) do
            FILE.delete(path..'/'..name,mode=='shallow' and '__' or mode=='clear' and 'all' or mode,rmSymlink)
        end
        if mode=='all' then
            return fs.remove(path)
        end
    elseif t=='symlink' and rmSymlink then
        return fs.remove(path)
    else
        return false
    end
end

local function scan(path,list)
    for _,name in next,fs.getDirectoryItems(path) do
        local full=path..'/'..name
        local info=fs.getInfo(full)
        if info.type=='directory' then
            scan(full,list)
        else
            table.insert(list,full)
        end
    end
end
---List all files recursively (no safety check, see FILE.isSafe)
---@param path string (no / at the end)
---@return string[] files
function FILE.listAll(path)
    local list={}
    scan(path,list)
    return list
end

return FILE
